# Sure - Deployment, Smoke, and Seed Notes

Baseline: upstream `we-promise/sure` release tag `v2026.12.9` (`11516da1e529cd6d335cc74040d152585cdf84a2`).

## Quick Start

```bash
./tester-env deploy    # Build image from editable source, start db+redis+web+worker, bootstrap admin
./tester-env seed      # Populate Demo Family (Miller Household) deterministically
./tester-env verify    # Assert services, DB seeded invariants/fingerprint, and authenticated UI routes
./tester-env reset     # Stop and remove containers + data volumes (preserves image)
```

## CLI Commands

| Command | Description |
|---------|-------------|
| `deploy` | Build `web` image from upstream `Dockerfile`, start `db`, `redis`, `web`, `worker`, wait for `/up` and Sidekiq worker, and create deterministic bootstrap admin `admin@example.com` |
| `seed` | Run `tester-env-seed.rb` inside `web` via `bin/rails runner` (idempotent clean-slate population of Demo Family) |
| `verify` | Check `/up` (200), `/sessions/new` (200), running services, `tester-env-verify.rb` DB invariants + `VERIFY_FINGERPRINT`, and authenticated HTML checks for admin & partner |
| `reset` | Run `docker compose down -v --remove-orphans` (removes `app-storage`, `postgres-data`, `redis-data` volumes; preserves `IMAGE_TAG` image) |
| `stop` | Run `docker compose stop` (preserves containers and data volumes) |
| `status` | Show `docker compose ps`, `/up` and `/sessions/new` HTTP codes, URLs, credentials, and image tag |
| `logs` | Follow container logs (`./tester-env logs [web|worker|db|redis]`) |
| `help` | Show CLI usage and environment variables |

Options:
- `--run-id <id>` scopes `PROJECT_NAME` (`tester-env-sure-<id>`), containers, network, and volumes for parallel runs.
- `--port <port>` sets host port for `web` (default `3000`, container port `3000`).
- `IMAGE_TAG` (exported by `scripts/rl-env`) controls the Docker image name (default `tester-env-sure:dev`); `RUN_ID` is never baked into the image name.

## Build and Services

`docker-compose.tester-env.yml` builds directly from upstream's multi-stage `Dockerfile` (Ruby 3.4.13-slim, Rails 8.1.4.1, `importmap-rails` + `propshaft` + `tailwindcss-rails`, no Node build step) and runs four services:

- `db`: `postgres:16` (`sure_production`, user `sure_user`, volume `postgres-data`)
- `redis`: `redis:7.0.4` (volume `redis-data`)
- `web`: Puma on `:3000`, `pull_policy: never`, volume `app-storage` (`/rails/storage`)
- `worker`: `bundle exec sidekiq` using the same built image, `pull_policy: never`, volume `app-storage`

Measured build/deploy timings (host baseline):
- Cold build: ~216.3s
- Incremental source-only rebuild: ~7.8s (cached deploy ~39s)

## Environment Variables

Offline-safe defaults configured in `docker-compose.tester-env.yml` and `./tester-env`:

| Variable | Value / Purpose |
|----------|-----------------|
| `SELF_HOSTED` | `"true"` |
| `RAILS_FORCE_SSL` / `RAILS_ASSUME_SSL` | `"false"` (plain HTTP on `:3000`) |
| `ONBOARDING_STATE` | `"open"` |
| `SECRET_KEY_BASE` | Fixed 64-byte hex string for deterministic Active Record encryption across resets |
| `MARKET_DATA_SYNC_ENABLED` / `AUTO_SYNC_ENABLED` | `"0"` (disables external market/auto-sync jobs) |
| `POSTHOG_FEEDBACK_ENABLED` | `"false"` |
| `POSTHOG_KEY`, `OPENAI_ACCESS_TOKEN`, `SENTRY_DSN`, `SMTP_ADDRESS`, `EXCHANGE_RATE_PROVIDER`, `SECURITIES_PROVIDER`, `SECURITIES_PROVIDERS` | `""` (empty for offline determinism) |
| `IMAGE_TAG` | Docker image tag (default `tester-env-sure:dev`) |
| `RUN_ID` | Optional run suffix for compose project/containers/volumes |
| `PORT` | Host web port (default `3000`) |
| `TESTER_ENV_BROWSER_ORIGIN` | Browser-visible origin logged by CLI (default `http://localhost:${PORT}`) |
| `SURE_ADMIN_EMAIL` / `SURE_ADMIN_PASSWORD` | Bootstrap admin credentials (default `admin@example.com` / `Password1!`) |
| `SURE_PARTNER_EMAIL` / `SURE_PARTNER_PASSWORD` | Partner credentials (default `partner@example.com` / `Password1!`) |
| `SURE_SEED_DATE` | Optional ISO date anchor for `tester-env-seed.rb` / `tester-env-verify.rb` (default `Date.current`; verified at `2026-12-19`) |

## Credentials

- **Admin (`super_admin`)**: `admin@example.com` / `Password1!` — owns 6 household accounts (Net Worth `$155,753.97`).
- **Partner (`member`)**: `partner@example.com` / `Password1!` — owns private `Jordan Personal Checking` (`$1,850.00`) plus shared access (`full_control` on `Family Checking`, `read_write` on `Emergency High-Yield Savings`, `read_only` on `Rewards Credit Card`, `Retirement Brokerage`, `Primary Residence`, `Home Mortgage`; Net Worth `$157,603.97`).

Both users are seeded with `onboarded_at` set and `preview_features_enabled = true` so Goals, Bills (`/bills`), Cash Flow, Portfolios, and Insights render without gating.

## Seeded State (`tester-env-seed.rb` / `tester-env-seed.json`)

Profile: **Miller Household** (`Demo Family`), anchored to `SURE_SEED_DATE` (verified at `2026-12-19`):

- **Accounts (7)**: `Family Checking` (`$5,423.64`), `Emergency High-Yield Savings` (`$16,627.50`), `Jordan Personal Checking` (`$1,850.00`, partner-only), `Rewards Credit Card` (`$262.55`), `Retirement Brokerage` (`$22,000.00`: `$1,500.00` cash + `60 VTI @ $280` + `50 BND @ $74` via local `Security::Price` rows), `Primary Residence` (`$420,000.00`), `Home Mortgage` (`$308,034.62`).
- **Entries (79)**: 3+ months of payroll inflows, freelance income, expenses, internal transfers, credit card payments, uncategorized/untagged/no-merchant `Farmer's Market Cash` (`$35.00`), and excluded `Reimbursed Team Lunch` (`$28.50`).
- **Categories (14)**, **Tags (5)**, **Merchants (8)**: includes hierarchical `Housing` and `Food & Dining`, empty `Travel` category, and unused `vacation-2026` tag.
- **Rules**: 2 rule groups (`Everyday Merchants`, `Subscriptions`) and 6 rules (including paused `StreamFlix -> Entertainment`).
- **Budgets (2)**: previous and current month (`$3,150.00` budgeted spending in current month).
- **Goals (5)**: active (`Emergency Fund` with 1 open `$500` pledge, `Summer Vacation`, `Home Improvement Reserve`), paused (`Kitchen Appliance Upgrade`), completed (`Laptop Replacement`).
- **Recurring Bills/Series (5)**: paid (`ConEd Electric`), overdue (`Metro Transit Pass`), upcoming subscription (`StreamFlix`), income (`Acme Corp Payroll`), paused (`Annual Cloud Backup`).

## Reset and Verification Notes

- `./tester-env reset && ./tester-env deploy` brings up a fresh unseeded `Demo Family` with only `admin@example.com` bootstrapped; running `./tester-env verify` before `./tester-env seed` exits `1` (`UNSEEDED`).
- `./tester-env seed` clears existing family/security/exchange-rate/setting/invite data, clears Rails cache and Sidekiq queues, and deterministically populates the household state.
- Verified determinism across repeated seeds and two full `reset -> deploy -> seed -> verify` cycles (`VERIFY_FINGERPRINT=39ec5475a3e6e5d419b0183d3c1e9e3debc11f0b319f8530efc0f7cf46e4c813` at `2026-12-19`).
- Browser smoke verified in Chromium at `http://host.docker.internal:3000/` for both `admin@example.com` and `partner@example.com` (0 JS console errors).
