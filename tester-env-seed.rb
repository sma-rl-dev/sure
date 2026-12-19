# Deterministic, idempotent seed script for Sure (we-promise/sure v2026.12.9).
# Executed inside the web container via:
#   ./tester-env seed
#
# Creates a coherent, offline-safe household dataset ("Demo Family" / Miller
# Household) covering multi-user permissions, all core account types, trades
# with local security prices, transfers, loan amortization, categories, tags,
# merchants, rules/groups, budgets, goals/pledges, and recurring bills.

require "digest"
require "json"
require "sidekiq/api"

ANCHOR_DATE = Date.parse(ENV.fetch("SURE_SEED_DATE", Date.current.iso8601))
ANCHOR_TIME = ANCHOR_DATE.in_time_zone("UTC").change(hour: 12, min: 0, sec: 0)

ADMIN_EMAIL = ENV.fetch("SURE_ADMIN_EMAIL", "admin@example.com").strip.downcase
ADMIN_PASSWORD = ENV.fetch("SURE_ADMIN_PASSWORD", "Password1!")
PARTNER_EMAIL = ENV.fetch("SURE_PARTNER_EMAIL", "partner@example.com").strip.downcase
PARTNER_PASSWORD = ENV.fetch("SURE_PARTNER_PASSWORD", "Password1!")

CUR_MONTH = ANCHOR_DATE.beginning_of_month
PREV_MONTH = CUR_MONTH << 1
TWO_MONTHS_AGO = CUR_MONTH << 2
SIX_MONTHS_AGO = CUR_MONTH << 6

def clamp_cur_month(day_offset)
  [ CUR_MONTH + day_offset.days, ANCHOR_DATE ].min
end

def reset_existing_data!
  ActiveRecord::Base.transaction do
    SsoAuditLog.delete_all
    FamilyMerchantAssociation.delete_all
    ImpersonationSessionLog.delete_all
    ApiKey.where(display_key: ApiKey::DEMO_MONITORING_KEY).delete_all
    Subscription.where.not(status: %w[canceled incomplete_expired]).update_all(status: "canceled")
    User.where(role: "super_admin").update_all(role: "admin")

    Family.find_each do |family|
      family.destroy!
    end

    Setting.destroy_all
    InviteCode.destroy_all
    ExchangeRate.destroy_all
    Security::Price.delete_all
    Security::Split.delete_all
    Security.destroy_all
  end

  Rails.cache.clear
end

def create_txn!(account, amount, name, date:, category: nil, merchant: nil, tags: [], excluded: false, notes: nil)
  txn = Transaction.new(category: category, merchant: merchant)
  entry = account.entries.create!(
    entryable: txn,
    amount: amount,
    name: name,
    currency: account.currency,
    date: date,
    excluded: excluded,
    notes: notes
  )
  tags.each { |tag| Tagging.create!(tag: tag, taggable: txn) }
  entry
end

def create_xfer!(from_account, to_account, amount, name, date:)
  outflow = from_account.entries.create!(
    entryable: Transaction.new,
    amount: amount,
    name: name,
    currency: from_account.currency,
    date: date
  )
  inflow = to_account.entries.create!(
    entryable: Transaction.new,
    amount: -amount,
    name: name,
    currency: to_account.currency,
    date: date
  )
  Transfer.create!(
    inflow_transaction: inflow.entryable,
    outflow_transaction: outflow.entryable,
    status: "confirmed"
  )
  [ outflow, inflow ]
end

def create_opening_anchor!(account, amount, date:)
  account.entries.create!(
    entryable: Valuation.new(kind: "opening_anchor"),
    amount: amount,
    name: Valuation.build_opening_anchor_name(account.accountable_type),
    currency: account.currency,
    date: date
  )
end

def create_current_anchor!(account, amount, date:)
  account.entries.create!(
    entryable: Valuation.new(kind: "current_anchor"),
    amount: amount,
    name: Valuation.build_current_anchor_name(account.accountable_type),
    currency: account.currency,
    date: date
  )
end

puts "==> Seeding Sure (anchor=#{ANCHOR_DATE.iso8601})"

reset_existing_data!
MobileDevice.shared_oauth_application

family = nil
admin = nil
partner = nil

ActiveRecord::Base.transaction do
  User.lock_first_user_role!
  family = Family.create!(
    name: "Demo Family",
    currency: "USD",
    locale: "en",
    country: "US",
    timezone: "America/New_York",
    date_format: "%m-%d-%Y",
    auto_sync_on_login: false
  )

  admin = family.users.create!(
    email: ADMIN_EMAIL,
    password: ADMIN_PASSWORD,
    password_confirmation: ADMIN_PASSWORD,
    first_name: "Admin",
    last_name: "Miller",
    role: "super_admin",
    onboarded_at: ANCHOR_TIME,
    set_onboarding_goals_at: ANCHOR_TIME,
    set_onboarding_preferences_at: ANCHOR_TIME,
    preferences: { "preview_features_enabled" => true }
  )

  partner = family.users.create!(
    email: PARTNER_EMAIL,
    password: PARTNER_PASSWORD,
    password_confirmation: PARTNER_PASSWORD,
    first_name: "Jordan",
    last_name: "Miller",
    role: "member",
    onboarded_at: ANCHOR_TIME,
    set_onboarding_goals_at: ANCHOR_TIME,
    set_onboarding_preferences_at: ANCHOR_TIME,
    preferences: { "preview_features_enabled" => true }
  )

  # --- Categories ---
  cat_salary = family.categories.create!(name: "Salary", color: "#10b981", lucide_icon: "circle-dollar-sign")
  cat_freelance = family.categories.create!(name: "Freelance", color: "#059669", lucide_icon: "briefcase")

  cat_housing = family.categories.create!(name: "Housing", color: "#dc2626", lucide_icon: "home")
  cat_mortgage = family.categories.create!(name: "Mortgage & Rent", parent: cat_housing, color: "#b91c1c", lucide_icon: "home")
  cat_utilities = family.categories.create!(name: "Utilities", parent: cat_housing, color: "#991b1b", lucide_icon: "lightbulb")

  cat_food = family.categories.create!(name: "Food & Dining", color: "#ea580c", lucide_icon: "utensils")
  cat_groceries = family.categories.create!(name: "Groceries", parent: cat_food, color: "#c2410c", lucide_icon: "shopping-bag")
  cat_restaurants = family.categories.create!(name: "Restaurants", parent: cat_food, color: "#9a3412", lucide_icon: "utensils")
  cat_coffee = family.categories.create!(name: "Coffee Shops", parent: cat_food, color: "#7c2d12", lucide_icon: "coffee")

  cat_transport = family.categories.create!(name: "Transportation", color: "#2563eb", lucide_icon: "car")
  cat_entertainment = family.categories.create!(name: "Entertainment", color: "#7c3aed", lucide_icon: "film")
  cat_healthcare = family.categories.create!(name: "Healthcare", color: "#db2777", lucide_icon: "stethoscope")
  cat_shopping = family.categories.create!(name: "Shopping", color: "#0891b2", lucide_icon: "shopping-cart")
  # Zero-spend edge-case category (0 transactions)
  cat_travel = family.categories.create!(name: "Travel", color: "#0d9488", lucide_icon: "plane")

  # --- Tags ---
  tag_recurring = family.tags.create!(name: "recurring", color: "#6471eb")
  tag_tax = family.tags.create!(name: "tax-deductible", color: "#4da568")
  tag_shared = family.tags.create!(name: "shared-household", color: "#e99537")
  tag_reimbursable = family.tags.create!(name: "reimbursable", color: "#db5a54")
  # Unused edge-case tag (0 transactions)
  tag_unused = family.tags.create!(name: "vacation-2026", color: "#805dee")

  # --- Merchants ---
  m_acme = family.merchants.create!(name: "Acme Corp", color: "#10b981")
  m_whole_foods = family.merchants.create!(name: "Whole Foods Market", color: "#4da568")
  m_trader_joes = family.merchants.create!(name: "Trader Joe's", color: "#e99537")
  m_blue_bottle = family.merchants.create!(name: "Blue Bottle Coffee", color: "#7c2d12")
  m_coned = family.merchants.create!(name: "ConEd Electric", color: "#6471eb")
  m_metro = family.merchants.create!(name: "Metro Transit", color: "#2563eb")
  m_streamflix = family.merchants.create!(name: "StreamFlix", color: "#7c3aed")
  m_pharmacy = family.merchants.create!(name: "City Pharmacy", color: "#db2777")

  # --- Accounts & Multi-user Shares ---
  checking = family.accounts.create!(
    accountable: Depository.new(subtype: "checking"),
    name: "Family Checking",
    balance: 0,
    currency: "USD",
    owner: admin
  )
  AccountShare.create!(account: checking, user: partner, permission: "full_control")

  savings = family.accounts.create!(
    accountable: Depository.new(subtype: "savings"),
    name: "Emergency High-Yield Savings",
    balance: 0,
    currency: "USD",
    owner: admin
  )
  AccountShare.create!(account: savings, user: partner, permission: "read_write")

  credit_card = family.accounts.create!(
    accountable: CreditCard.new,
    name: "Rewards Credit Card",
    balance: 0,
    currency: "USD",
    owner: admin
  )
  AccountShare.create!(account: credit_card, user: partner, permission: "read_only")

  brokerage = family.accounts.create!(
    accountable: Investment.new,
    name: "Retirement Brokerage",
    balance: 0,
    currency: "USD",
    owner: admin
  )
  AccountShare.create!(account: brokerage, user: partner, permission: "read_only")

  property = family.accounts.create!(
    accountable: Property.new,
    name: "Primary Residence",
    balance: 0,
    currency: "USD",
    owner: admin
  )
  AccountShare.create!(account: property, user: partner, permission: "read_only")

  mortgage = family.accounts.create!(
    accountable: Loan.new(
      subtype: "mortgage",
      rate_type: "fixed",
      interest_rate: 5.75,
      term_months: 360,
      start_date: SIX_MONTHS_AGO,
      initial_balance: 310_000,
      down_payment: 110_000,
      principal_only_transfers: true
    ),
    name: "Home Mortgage",
    balance: 0,
    currency: "USD",
    owner: admin
  )
  AccountShare.create!(account: mortgage, user: partner, permission: "read_only")

  partner_checking = family.accounts.create!(
    accountable: Depository.new(subtype: "checking"),
    name: "Jordan Personal Checking",
    balance: 0,
    currency: "USD",
    owner: partner
  )

  # --- Opening Anchors ---
  create_opening_anchor!(checking, 25_000, date: SIX_MONTHS_AGO)
  create_opening_anchor!(savings, 15_000, date: SIX_MONTHS_AGO)
  create_opening_anchor!(credit_card, 0, date: SIX_MONTHS_AGO)
  create_opening_anchor!(brokerage, 0, date: SIX_MONTHS_AGO)
  create_opening_anchor!(property, 410_000, date: SIX_MONTHS_AGO)
  create_current_anchor!(property, 420_000, date: ANCHOR_DATE)
  create_opening_anchor!(mortgage, 310_000, date: SIX_MONTHS_AGO)
  create_opening_anchor!(partner_checking, 1_500, date: SIX_MONTHS_AGO)

  # --- Securities & Offline Prices (no external Yahoo/market fetch) ---
  sec_vti = Security.create!(ticker: "VTI", name: "Vanguard Total Stock Market ETF", country_code: "US")
  sec_bnd = Security.create!(ticker: "BND", name: "Vanguard Total Bond Market ETF", country_code: "US")

  trade_date = SIX_MONTHS_AGO + 2.days
  Security::Price.create!(security: sec_vti, date: trade_date, price: 250.00, currency: "USD", carried_forward: false)
  Security::Price.create!(security: sec_vti, date: PREV_MONTH, price: 265.00, currency: "USD", carried_forward: false)
  Security::Price.create!(security: sec_vti, date: ANCHOR_DATE, price: 280.00, currency: "USD", carried_forward: false)

  Security::Price.create!(security: sec_bnd, date: trade_date, price: 70.00, currency: "USD", carried_forward: false)
  Security::Price.create!(security: sec_bnd, date: PREV_MONTH, price: 72.00, currency: "USD", carried_forward: false)
  Security::Price.create!(security: sec_bnd, date: ANCHOR_DATE, price: 74.00, currency: "USD", carried_forward: false)

  # Seed $18,000 initial brokerage contribution + $1,000 in prev_month + $1,000 in cur_month = $20,000 cash contributed
  create_xfer!(checking, brokerage, 18_000, "Initial Brokerage Funding", date: SIX_MONTHS_AGO + 1.day)
  create_xfer!(checking, brokerage, 1_000, "Monthly Brokerage Contribution", date: PREV_MONTH + 10.days)
  create_xfer!(checking, brokerage, 1_000, "Monthly Brokerage Contribution", date: clamp_cur_month(0))

  # Buy 60 VTI @ $250 ($15,000) and 50 BND @ $70 ($3,500) -> $18,500 invested, $1,500 cash left, $20,500 holdings -> $22,000 total
  brokerage.entries.create!(
    entryable: Trade.new(security: sec_vti, qty: 60, price: 250.00, currency: "USD", investment_activity_label: "Buy"),
    amount: 15_000.00,
    name: "Buy 60 VTI",
    currency: "USD",
    date: trade_date
  )
  brokerage.entries.create!(
    entryable: Trade.new(security: sec_bnd, qty: 50, price: 70.00, currency: "USD", investment_activity_label: "Buy"),
    amount: 3_500.00,
    name: "Buy 50 BND",
    currency: "USD",
    date: trade_date
  )

  # --- Mortgage Scheduled Amortization Payments (Principal transfer + Interest expense) ---
  mortgage.loan.reload.amortization_schedule.payments.each do |payment|
    break if payment.date > ANCHOR_DATE

    create_xfer!(checking, mortgage, payment.principal.amount, "Mortgage Principal", date: payment.date)
    create_txn!(checking, payment.interest.amount, "Mortgage Interest", date: payment.date, category: cat_mortgage, tags: [ tag_recurring ])
  end

  # --- Two Months Ago Transactions ---
  create_txn!(checking, -4_500.00, "Acme Corp Payroll", date: TWO_MONTHS_AGO + 1.day, category: cat_salary, merchant: m_acme, tags: [ tag_recurring ])
  create_txn!(checking, 140.00, "ConEd Electric", date: TWO_MONTHS_AGO + 4.days, category: cat_utilities, merchant: m_coned, tags: [ tag_recurring, tag_shared ])
  create_txn!(checking, 182.40, "Whole Foods Market", date: TWO_MONTHS_AGO + 8.days, category: cat_groceries, merchant: m_whole_foods, tags: [ tag_shared ])
  create_txn!(savings, -40.00, "HYSA Monthly Interest", date: TWO_MONTHS_AGO + 27.days, category: cat_salary)
  create_xfer!(checking, savings, 500.00, "Monthly Emergency Savings", date: TWO_MONTHS_AGO + 14.days)

  create_txn!(credit_card, 118.50, "Trader Joe's", date: TWO_MONTHS_AGO + 6.days, category: cat_groceries, merchant: m_trader_joes)
  create_txn!(credit_card, 74.00, "Bistro Verde", date: TWO_MONTHS_AGO + 12.days, category: cat_restaurants)
  create_txn!(credit_card, 18.99, "StreamFlix", date: TWO_MONTHS_AGO + 18.days, category: cat_entertainment, merchant: m_streamflix, tags: [ tag_recurring ])
  create_xfer!(checking, credit_card, 211.49, "Credit Card Payment", date: TWO_MONTHS_AGO + 24.days)

  # --- Previous Month Transactions ---
  create_txn!(checking, -4_500.00, "Acme Corp Payroll", date: PREV_MONTH + 1.day, category: cat_salary, merchant: m_acme, tags: [ tag_recurring ])
  create_txn!(checking, -1_200.00, "Design Consulting", date: PREV_MONTH + 12.days, category: cat_freelance, tags: [ tag_tax ])
  create_txn!(checking, 148.00, "ConEd Electric", date: PREV_MONTH + 4.days, category: cat_utilities, merchant: m_coned, tags: [ tag_recurring, tag_shared ])
  create_txn!(checking, 196.20, "Whole Foods Market", date: PREV_MONTH + 9.days, category: cat_groceries, merchant: m_whole_foods, tags: [ tag_shared ])
  create_txn!(checking, 48.00, "City Pharmacy", date: PREV_MONTH + 15.days, category: cat_healthcare, merchant: m_pharmacy, tags: [ tag_reimbursable ])
  create_txn!(savings, -42.50, "HYSA Monthly Interest", date: PREV_MONTH + 27.days, category: cat_salary)
  create_xfer!(checking, savings, 500.00, "Monthly Emergency Savings", date: PREV_MONTH + 14.days)

  create_txn!(credit_card, 134.80, "Trader Joe's", date: PREV_MONTH + 5.days, category: cat_groceries, merchant: m_trader_joes)
  create_txn!(credit_card, 88.50, "Osteria Neighborhood", date: PREV_MONTH + 11.days, category: cat_restaurants)
  create_txn!(credit_card, 16.50, "Blue Bottle Coffee", date: PREV_MONTH + 14.days, category: cat_coffee, merchant: m_blue_bottle)
  create_txn!(credit_card, 127.00, "Metro Transit Pass", date: PREV_MONTH + 16.days, category: cat_transport, merchant: m_metro, tags: [ tag_recurring ])
  create_txn!(credit_card, 18.99, "StreamFlix", date: PREV_MONTH + 18.days, category: cat_entertainment, merchant: m_streamflix, tags: [ tag_recurring ])
  create_txn!(credit_card, 94.00, "Home Goods Store", date: PREV_MONTH + 21.days, category: cat_shopping)
  create_xfer!(checking, credit_card, 479.79, "Credit Card Payment", date: PREV_MONTH + 25.days)

  # --- Current Month Transactions (clamped <= ANCHOR_DATE) ---
  payroll_cur = create_txn!(checking, -4_500.00, "Acme Corp Payroll", date: clamp_cur_month(0), category: cat_salary, merchant: m_acme, tags: [ tag_recurring ])
  coned_cur = create_txn!(checking, 152.00, "ConEd Electric", date: clamp_cur_month(3), category: cat_utilities, merchant: m_coned, tags: [ tag_recurring, tag_shared ])
  create_txn!(checking, 164.50, "Whole Foods Market", date: clamp_cur_month(7), category: cat_groceries, merchant: m_whole_foods, tags: [ tag_shared ])
  create_txn!(checking, 36.00, "City Pharmacy", date: clamp_cur_month(11), category: cat_healthcare, merchant: m_pharmacy, tags: [ tag_reimbursable ])
  # Edge case: uncategorized, untagged, no-merchant cash purchase
  create_txn!(checking, 35.00, "Farmer's Market Cash", date: clamp_cur_month(14), category: nil, merchant: nil, notes: "Weekend produce stand")
  # Edge case: excluded transaction (reimbursed work expense)
  create_txn!(checking, 28.50, "Reimbursed Team Lunch", date: clamp_cur_month(15), category: cat_restaurants, tags: [ tag_reimbursable ], excluded: true)

  create_xfer!(checking, savings, 500.00, "Monthly Emergency Savings", date: clamp_cur_month(14))
  create_txn!(savings, -45.00, "HYSA Monthly Interest", date: clamp_cur_month(17), category: cat_salary)

  create_txn!(credit_card, 142.30, "Trader Joe's", date: clamp_cur_month(4), category: cat_groceries, merchant: m_trader_joes, tags: [ tag_shared ])
  create_txn!(credit_card, 92.00, "Corner Bistro", date: clamp_cur_month(9), category: cat_restaurants)
  create_txn!(credit_card, 18.25, "Blue Bottle Coffee", date: clamp_cur_month(12), category: cat_coffee, merchant: m_blue_bottle)
  create_txn!(credit_card, 110.00, "Hardware Supply", date: clamp_cur_month(16), category: cat_shopping)
  create_xfer!(checking, credit_card, 100.00, "Mid-Month Card Payment", date: clamp_cur_month(10))

  # --- Partner Personal Checking Transactions (not shared with admin) ---
  create_txn!(partner_checking, -500.00, "Personal Stipend", date: PREV_MONTH + 1.day, category: cat_salary)
  create_txn!(partner_checking, 85.00, "Indie Bookstore", date: PREV_MONTH + 14.days, category: cat_shopping)
  create_txn!(partner_checking, 65.00, "Coffee Club", date: clamp_cur_month(5), category: cat_coffee, merchant: m_blue_bottle)

  # --- Rules & Rule Groups ---
  rg_everyday = family.rule_groups.find_or_create_named!("Everyday Merchants")
  rg_subs = family.rule_groups.find_or_create_named!("Subscriptions")

  family.rules.create!(
    name: "Blue Bottle -> Coffee Shops",
    resource_type: "transaction",
    active: true,
    rule_group: rg_everyday,
    conditions_attributes: [
      { condition_type: "transaction_name", operator: "like", value: "Blue Bottle" }
    ],
    actions_attributes: [
      { action_type: "set_transaction_category", value: cat_coffee.id },
      { action_type: "set_transaction_merchant", value: m_blue_bottle.id }
    ]
  )

  family.rules.create!(
    name: "Whole Foods -> Groceries",
    resource_type: "transaction",
    active: true,
    rule_group: rg_everyday,
    conditions_attributes: [
      { condition_type: "transaction_name", operator: "like", value: "Whole Foods" }
    ],
    actions_attributes: [
      { action_type: "set_transaction_category", value: cat_groceries.id },
      { action_type: "set_transaction_merchant", value: m_whole_foods.id }
    ]
  )

  # Paused rule edge case
  family.rules.create!(
    name: "StreamFlix -> Entertainment",
    resource_type: "transaction",
    active: false,
    rule_group: rg_subs,
    conditions_attributes: [
      { condition_type: "transaction_name", operator: "like", value: "StreamFlix" }
    ],
    actions_attributes: [
      { action_type: "set_transaction_category", value: cat_entertainment.id }
    ]
  )

  # Ungrouped rule
  family.rules.create!(
    name: "Large Household Expense Tag",
    resource_type: "transaction",
    active: true,
    rule_group: nil,
    conditions_attributes: [
      { condition_type: "transaction_amount", operator: ">", value: "150" }
    ],
    actions_attributes: [
      { action_type: "set_transaction_tags", value: [ tag_shared.id ] }
    ]
  )

  # --- Budgets (Previous Month + Current Month) ---
  budget_allocations = {
    cat_groceries => 450,
    cat_restaurants => 200,
    cat_coffee => 80,
    cat_utilities => 250,
    cat_entertainment => 100,
    cat_healthcare => 120,
    cat_transport => 150,
    cat_shopping => 200,
    cat_mortgage => 1600,
    cat_travel => 0
  }

  [ PREV_MONTH, CUR_MONTH ].each do |month_start|
    budget = family.budgets.create!(
      start_date: month_start,
      end_date: month_start.end_of_month,
      currency: "USD",
      budgeted_spending: budget_allocations.values.sum,
      expected_income: 5700
    )
    budget.sync_budget_categories
    budget_allocations.each do |cat, amount|
      bc = budget.budget_categories.find_by!(category: cat)
      bc.update!(budgeted_spending: amount)
    end
  end
  Budget::RolloverCalculator.new(family: family, user: nil).recompute!

  # --- Sync all accounts synchronously to compute balances & holdings offline ---
  family.accounts.order(:name).each do |account|
    sync = Sync.create!(syncable: account)
    sync.perform
    raise "Sync failed for #{account.name}: #{sync.error}" if sync.failed?
  end

  # --- Goals (covering active, paused, completed, and open pledge) ---
  g_emergency = family.goals.new(
    name: "Emergency Fund",
    target_amount: 20_000,
    target_date: CUR_MONTH >> -12,
    currency: "USD",
    color: "#4da568",
    state: "active"
  )
  g_emergency.goal_accounts.build(account: savings, allocated_amount: 12_000)
  g_emergency.save!
  g_emergency.goal_pledges.create!(
    account: savings,
    amount: 500,
    currency: "USD",
    kind: "transfer",
    status: "open",
    expires_at: ANCHOR_TIME + 7.days
  )

  g_vacation = family.goals.new(
    name: "Summer Vacation",
    target_amount: 6_000,
    target_date: CUR_MONTH >> -6,
    currency: "USD",
    color: "#6471eb",
    state: "active"
  )
  g_vacation.goal_accounts.build(account: savings, allocated_amount: 4_500)
  g_vacation.save!

  g_home = family.goals.new(
    name: "Home Improvement Reserve",
    target_amount: 5_000,
    target_date: nil,
    currency: "USD",
    color: "#e99537",
    state: "active"
  )
  g_home.goal_accounts.build(account: checking, allocated_amount: 1_500)
  g_home.save!

  g_kitchen = family.goals.new(
    name: "Kitchen Appliance Upgrade",
    target_amount: 2_500,
    target_date: CUR_MONTH >> -9,
    currency: "USD",
    color: "#db5a54",
    state: "paused"
  )
  g_kitchen.goal_accounts.build(account: checking, allocated_amount: 800)
  g_kitchen.save!

  g_laptop = family.goals.new(
    name: "Laptop Replacement",
    target_amount: 1_800,
    target_date: PREV_MONTH,
    currency: "USD",
    color: "#805dee",
    state: "completed"
  )
  g_laptop.goal_accounts.build(account: checking, allocated_amount: 1_800)
  g_laptop.save!
  g_laptop.update_columns(completed_at: ANCHOR_TIME)

  # --- Recurring Bills / Subscriptions / Income ---
  # 1. Paid this month: ConEd Electric
  coned_due = clamp_cur_month(3)
  rec_coned = family.recurring_transactions.new(
    name: "ConEd Electric",
    amount: 152.00,
    bill_type: "bill",
    category: cat_utilities,
    merchant: m_coned,
    account: checking,
    currency: "USD",
    status: "active",
    manual: true,
    expected_day_of_month: coned_due.day,
    anchor_date: coned_due,
    last_occurrence_date: coned_due,
    next_expected_date: coned_due
  )
  rec_coned.recurrence_rules.build(frequency: "monthly", interval: 1, day_of_month: coned_due.day, position: 0)
  rec_coned.save!

  # 2. Overdue bill: Metro Transit Pass (due 5 days before anchor)
  transit_due = ANCHOR_DATE - 5.days
  rec_transit = family.recurring_transactions.new(
    name: "Metro Transit Pass",
    amount: 127.00,
    bill_type: "bill",
    category: cat_transport,
    merchant: m_metro,
    account: credit_card,
    currency: "USD",
    status: "active",
    manual: true,
    expected_day_of_month: transit_due.day,
    anchor_date: transit_due,
    last_occurrence_date: transit_due,
    next_expected_date: transit_due
  )
  rec_transit.recurrence_rules.build(frequency: "monthly", interval: 1, day_of_month: transit_due.day, position: 0)
  rec_transit.save!

  # 3. Upcoming subscription: StreamFlix (due 6 days after anchor)
  streamflix_due = ANCHOR_DATE + 6.days
  rec_streamflix = family.recurring_transactions.new(
    name: "StreamFlix",
    amount: 18.99,
    bill_type: "subscription",
    category: cat_entertainment,
    merchant: m_streamflix,
    account: credit_card,
    currency: "USD",
    status: "active",
    manual: true,
    autopay: true,
    expected_day_of_month: streamflix_due.day,
    anchor_date: streamflix_due,
    last_occurrence_date: streamflix_due,
    next_expected_date: streamflix_due
  )
  rec_streamflix.recurrence_rules.build(frequency: "monthly", interval: 1, day_of_month: streamflix_due.day, position: 0)
  rec_streamflix.save!

  # 4. Active income: Acme Corp Payroll
  payroll_due = clamp_cur_month(0)
  rec_payroll = family.recurring_transactions.new(
    name: "Acme Corp Payroll",
    amount: -4_500.00,
    bill_type: "income",
    merchant: m_acme,
    account: checking,
    currency: "USD",
    status: "active",
    manual: true,
    expected_day_of_month: payroll_due.day,
    anchor_date: payroll_due,
    last_occurrence_date: payroll_due,
    next_expected_date: payroll_due
  )
  rec_payroll.recurrence_rules.build(frequency: "monthly", interval: 1, day_of_month: payroll_due.day, position: 0)
  rec_payroll.save!

  # 5. Paused subscription edge case: Annual Cloud Backup
  backup_due = PREV_MONTH + 14.days
  rec_backup = family.recurring_transactions.new(
    name: "Annual Cloud Backup",
    amount: 99.00,
    bill_type: "subscription",
    category: cat_shopping,
    account: credit_card,
    currency: "USD",
    status: "paused",
    manual: true,
    expected_day_of_month: backup_due.day,
    anchor_date: backup_due,
    last_occurrence_date: backup_due,
    next_expected_date: backup_due
  )
  rec_backup.recurrence_rules.build(frequency: "yearly", interval: 1, month_of_year: backup_due.month, day_of_month: backup_due.day, position: 0)
  rec_backup.save!

  # Link paid allocations after_commit occurrences exist (note: inside transaction, after_commit runs after block,
  # so we generate occurrences explicitly here and attach paid allocations).
  [ rec_coned, rec_transit, rec_streamflix, rec_payroll ].each do |series|
    RecurringTransaction::OccurrenceGenerator.new(series).generate!
  end

  if (occ_coned = rec_coned.recurring_occurrences.find_by(due_on: coned_due))
    occ_coned.allocations.create!(
      entry: coned_cur,
      allocated_amount: 152.00,
      currency: "USD",
      state: "confirmed",
      source: "user_confirmed",
      paid_on: coned_cur.date
    )
    occ_coned.close!("paid", source: "user")
    occ_coned.update_columns(closed_at: ANCHOR_TIME)
  end

  if (occ_payroll = rec_payroll.recurring_occurrences.find_by(due_on: payroll_due))
    occ_payroll.allocations.create!(
      entry: payroll_cur,
      allocated_amount: 4_500.00,
      currency: "USD",
      state: "confirmed",
      source: "user_confirmed",
      paid_on: payroll_cur.date
    )
    occ_payroll.close!("paid", source: "user")
    occ_payroll.update_columns(closed_at: ANCHOR_TIME)
  end
end

# Drain delayed/queued background jobs (e.g. IdentifyRecurringTransactionsJob
# enqueued on transaction commit) so seeded state stays 100% deterministic.
Sidekiq::ScheduledSet.new.clear
Sidekiq::RetrySet.new.clear
Sidekiq::Queue.all.each(&:clear)

# Summary & deterministic fingerprint
family.reload
accounts_summary = family.accounts.order(:name).map { |a| [ a.name, a.accountable_type, a.balance.to_d.round(2).to_s("F") ] }
fingerprint_payload = {
  anchor_date: ANCHOR_DATE.iso8601,
  family: family.name,
  users: family.users.order(:email).map { |u| [ u.email, u.role ] },
  accounts: accounts_summary,
  categories: family.categories.order(:name).pluck(:name),
  tags: family.tags.order(:name).pluck(:name),
  merchants: family.merchants.order(:name).pluck(:name),
  rules: family.rules.order(:name).pluck(:name, :active),
  budgets: family.budgets.order(:start_date).map { |b| [ b.start_date.iso8601, b.budgeted_spending.to_d.round(2).to_s("F") ] },
  goals: family.goals.order(:name).pluck(:name, :state, :target_amount).map { |n, s, t| [ n, s, t.to_d.round(2).to_s("F") ] },
  recurring: family.recurring_transactions.order(:name).pluck(:name, :bill_type, :status)
}
fingerprint = Digest::SHA256.hexdigest(JSON.generate(fingerprint_payload))

puts "==> Seeded Demo Family:"
accounts_summary.each { |name, type, bal| puts "    #{name} (#{type}): $#{bal}" }
puts "==> Counts: users=#{family.users.count} accounts=#{family.accounts.count} entries=#{Entry.joins(:account).where(accounts: { family_id: family.id }).count} categories=#{family.categories.count} tags=#{family.tags.count} merchants=#{family.merchants.count} rules=#{family.rules.count} budgets=#{family.budgets.count} goals=#{family.goals.count} recurring=#{family.recurring_transactions.count}"
puts "SEED_FINGERPRINT=#{fingerprint}"
