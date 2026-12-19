# Deterministic verification script for Sure (we-promise/sure v2026.12.9).
# Executed inside the web container via:
#   ./tester-env verify
#
# Exits non-zero cleanly when unseeded (e.g. after reset -> deploy without seed)
# and exits 0 with deterministic fingerprint when seeded state matches.

require "digest"
require "json"

ANCHOR_DATE = Date.parse(ENV.fetch("SURE_SEED_DATE", Date.current.iso8601))
CUR_MONTH = ANCHOR_DATE.beginning_of_month
PREV_MONTH = CUR_MONTH << 1

ADMIN_EMAIL = ENV.fetch("SURE_ADMIN_EMAIL", "admin@example.com").strip.downcase
ADMIN_PASSWORD = ENV.fetch("SURE_ADMIN_PASSWORD", "Password1!")
PARTNER_EMAIL = ENV.fetch("SURE_PARTNER_EMAIL", "partner@example.com").strip.downcase
PARTNER_PASSWORD = ENV.fetch("SURE_PARTNER_PASSWORD", "Password1!")

def fail_unseeded!(msg)
  warn "UNSEEDED: #{msg}"
  exit 1
end

def fail_verify!(msg)
  warn "VERIFY FAILED: #{msg}"
  exit 1
end

family = Family.find_by(name: "Demo Family")
fail_unseeded!("Demo Family missing") unless family

admin = User.find_by_email_with_legacy_fallback(ADMIN_EMAIL)
partner = User.find_by_email_with_legacy_fallback(PARTNER_EMAIL)
fail_unseeded!("Admin user missing") unless admin
fail_unseeded!("Partner user #{PARTNER_EMAIL} missing") unless partner

fail_unseeded!("No accounts seeded") if family.accounts.count == 0

fail_verify!("Admin password mismatch") unless admin.authenticate(ADMIN_PASSWORD)
fail_verify!("Partner password mismatch") unless partner.authenticate(PARTNER_PASSWORD)
fail_verify!("Admin role must be super_admin") unless admin.super_admin?
fail_verify!("Partner role must be member") unless partner.member?
fail_verify!("Preview features must be enabled for admin") unless admin.preview_features_enabled?
fail_verify!("Preview features must be enabled for partner") unless partner.preview_features_enabled?

expected_accounts = {
  "Emergency High-Yield Savings" => [ "Depository", BigDecimal("16627.50") ],
  "Family Checking" => [ "Depository", BigDecimal("5423.64") ],
  "Home Mortgage" => [ "Loan", BigDecimal("308034.62") ],
  "Jordan Personal Checking" => [ "Depository", BigDecimal("1850.00") ],
  "Primary Residence" => [ "Property", BigDecimal("420000.00") ],
  "Retirement Brokerage" => [ "Investment", BigDecimal("22000.00") ],
  "Rewards Credit Card" => [ "CreditCard", BigDecimal("262.55") ]
}

actual_accounts = family.accounts.order(:name).index_by(&:name)
if actual_accounts.keys != expected_accounts.keys
  fail_verify!("Account names mismatch: got #{actual_accounts.keys.inspect}")
end

expected_accounts.each do |name, (expected_type, expected_bal)|
  acc = actual_accounts.fetch(name)
  fail_verify!("#{name} type=#{acc.accountable_type} expected #{expected_type}") unless acc.accountable_type == expected_type
  actual_bal = acc.balance.to_d.round(2)
  fail_verify!("#{name} balance=#{actual_bal} expected #{expected_bal}") unless actual_bal == expected_bal
end

fail_verify!("Admin accessible accounts count=#{admin.accessible_accounts.count} expected 6") unless admin.accessible_accounts.count == 6
fail_verify!("Partner accessible accounts count=#{partner.accessible_accounts.count} expected 7") unless partner.accessible_accounts.count == 7

brokerage = actual_accounts.fetch("Retirement Brokerage")
fail_verify!("Brokerage cash=#{brokerage.cash_balance.to_d.round(2)} expected 1500.00") unless brokerage.cash_balance.to_d.round(2) == BigDecimal("1500.00")
latest_holdings = brokerage.holdings.where(date: ANCHOR_DATE).order(:security_id)
holdings_val = latest_holdings.sum(:amount).to_d.round(2)
fail_verify!("Brokerage holdings value=#{holdings_val} expected 20500.00") unless holdings_val == BigDecimal("20500.00")

fail_verify!("Incomplete/failed syncs found") if Sync.where(syncable: family.accounts).where(status: %w[pending syncing failed]).exists?

expected_categories = [
  "Coffee Shops", "Entertainment", "Food & Dining", "Freelance", "Groceries",
  "Healthcare", "Housing", "Mortgage & Rent", "Restaurants", "Salary",
  "Shopping", "Transportation", "Travel", "Utilities"
]
actual_categories = family.categories.order(:name).pluck(:name)
fail_verify!("Categories mismatch: #{actual_categories.inspect}") unless actual_categories == expected_categories
travel_cat = family.categories.find_by!(name: "Travel")
fail_verify!("Travel category expected empty") unless travel_cat.transactions.count == 0

expected_tags = %w[recurring reimbursable shared-household tax-deductible vacation-2026]
actual_tags = family.tags.order(:name).pluck(:name)
fail_verify!("Tags mismatch: #{actual_tags.inspect}") unless actual_tags == expected_tags
unused_tag = family.tags.find_by!(name: "vacation-2026")
fail_verify!("vacation-2026 tag expected unused") unless unused_tag.taggings.count == 0

fail_verify!("Merchants count=#{family.merchants.count} expected 8") unless family.merchants.count == 8
fail_verify!("Rule groups count=#{family.rule_groups.count} expected 2") unless family.rule_groups.count == 2
fail_verify!("Rules count=#{family.rules.count} expected 6") unless family.rules.count == 6
paused_rule = family.rules.find_by!(name: "StreamFlix -> Entertainment")
fail_verify!("Paused rule expected inactive") if paused_rule.active?

fail_verify!("Budgets count=#{family.budgets.count} expected 2") unless family.budgets.count == 2
cur_budget = family.budgets.find_by(start_date: CUR_MONTH)
fail_verify!("Current month budget missing for #{CUR_MONTH}") unless cur_budget
fail_verify!("Current month budgeted_spending=#{cur_budget.budgeted_spending.to_d.round(2)} expected 3150.00") unless cur_budget.budgeted_spending.to_d.round(2) == BigDecimal("3150.00")

fail_verify!("Goals count=#{family.goals.count} expected 5") unless family.goals.count == 5
emergency_goal = family.goals.find_by!(name: "Emergency Fund")
fail_verify!("Emergency Fund open pledges=#{emergency_goal.open_pledges.count} expected 1") unless emergency_goal.open_pledges.count == 1
fail_verify!("Paused goal missing") unless family.goals.find_by(name: "Kitchen Appliance Upgrade", state: "paused")
fail_verify!("Completed goal missing") unless family.goals.find_by(name: "Laptop Replacement", state: "completed")

fail_verify!("Recurring series count=#{family.recurring_transactions.count} expected 5") unless family.recurring_transactions.count == 5
coned_series = family.recurring_transactions.find_by!(name: "ConEd Electric")
fail_verify!("ConEd Electric expected paid occurrence") unless coned_series.recurring_occurrences.paid.exists?
transit_series = family.recurring_transactions.find_by!(name: "Metro Transit Pass")
fail_verify!("Metro Transit Pass expected overdue occurrence") unless transit_series.recurring_occurrences.any?(&:overdue?)
fail_verify!("Annual Cloud Backup expected paused") unless family.recurring_transactions.find_by(name: "Annual Cloud Backup", status: "paused")

uncat_entry = family.entries.find_by(name: "Farmer's Market Cash")
fail_verify!("Uncategorized edge-case entry missing") unless uncat_entry && uncat_entry.transaction.category_id.nil? && uncat_entry.transaction.merchant_id.nil?
excluded_entry = family.entries.find_by(name: "Reimbursed Team Lunch")
fail_verify!("Excluded edge-case entry missing") unless excluded_entry&.excluded?

accounts_summary = family.accounts.order(:name).map { |a| [ a.name, a.accountable_type, a.balance.to_d.round(2).to_s("F") ] }
fingerprint_payload = {
  anchor_date: ANCHOR_DATE.iso8601,
  family: family.name,
  users: family.users.order(:email).map { |u| [ u.email, u.role ] },
  accounts: accounts_summary,
  categories: actual_categories,
  tags: actual_tags,
  merchants: family.merchants.order(:name).pluck(:name),
  rules: family.rules.order(:name).pluck(:name, :active),
  budgets: family.budgets.order(:start_date).map { |b| [ b.start_date.iso8601, b.budgeted_spending.to_d.round(2).to_s("F") ] },
  goals: family.goals.order(:name).pluck(:name, :state, :target_amount).map { |n, s, t| [ n, s, t.to_d.round(2).to_s("F") ] },
  recurring: family.recurring_transactions.order(:name).pluck(:name, :bill_type, :status)
}
fingerprint = Digest::SHA256.hexdigest(JSON.generate(fingerprint_payload))

puts "verify: DB seeded state OK (accounts=#{family.accounts.count}, entries=#{family.entries.count}, net_worth_admin=#{admin.accessible_accounts.assets.sum(:balance) - admin.accessible_accounts.liabilities.sum(:balance)})"
puts "VERIFY_FINGERPRINT=#{fingerprint}"
