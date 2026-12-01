# Deployment, configuration and status

Nothing in this branch has been deployed. Production (Supabase project
`qsislwwqnayfczbdrucb`, the Sites worker and Streamlit) still runs PR #4's v1.
Each step below needs the owner's go-ahead.

## Order of deployment

The three parts must go out in this order, because each depends on the one before.

1. **Database migrations** (additive; no data is deleted).
   ```sh
   # Back up first (Dashboard → Database → Backups, or pg_dump).
   supabase link --project-ref qsislwwqnayfczbdrucb
   supabase db push --dry-run     # review: only 20261201140000…140500 should be pending
   supabase db push
   ```
   `20261201140400_tjournal_legacy_backfill.sql` copies confirmed v1 trade
   entries into the trade lifecycle as `user_reported` (unverified). The v1 rows
   are not modified. It is idempotent: `select journal_private.backfill_legacy_trades();`
   can be re-run as the database owner.
2. **Edge Function**
   ```sh
   supabase functions deploy journal-gateway
   ```
   `verify_jwt = false` is already set in `supabase/config.toml` (the function
   checks its own bridge key).
3. **Sites worker** (ChatGPT plugin)
   ```sh
   cd integrations/chatgpt && npm ci && npm test && npm run build
   ```
   Publish the build in the existing Sites project, keeping its identity and
   private audience. Until this is redeployed, ChatGPT only sees the v1 tools.
4. **Streamlit**: redeploy from the branch once merged. No new secrets are needed.

### Rollback

- Worker and Edge Function: redeploy the previous version; v1 tools keep working against the new schema.
- Database: the migrations only add tables, columns, functions and policies.
  Rolling back means leaving them unused; do not drop tables that hold journal data.

## Environment

| Where | Name | Purpose |
| --- | --- | --- |
| Sites runtime secret | `JOURNAL_GATEWAY_KEY` | Bridge key to the Edge Function (its SHA-256 is in `journal_gateway_config`). Unchanged by this branch. |
| Edge Function | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` | Provided by Supabase. Never leaves the function. |
| Streamlit secrets | `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | User sign-in and all T-Journal data access (as the user). |
| Streamlit secrets | `AUTHORIZED_EMAILS` or `OWNER_EMAIL` | Who may sign in. |
| Streamlit secrets | `DATABASE_URL` | Legacy replay lab only. |
| Local only | `TJ_PG_DSN` | Points the T-Journal pages at a plain PostgreSQL (development). Never set it in a deployment. |
| Tests only | `TJ_TEST_DSN`, `TJ_E2E_DB` | Local test database. |

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| ChatGPT: “Unknown tool” for a v2 tool | The Sites worker has not been redeployed. |
| ChatGPT: `BACKEND_ERROR` on every v2 tool | Migrations not applied, or the Edge Function is still the v1 build. |
| Streamlit: “Could not load … (UNAUTHORISED)” | Session missing. Sign out and in again. |
| Streamlit: `SESSION_EXPIRED` loops | The refresh token was revoked. Sign in again. |
| A trade is missing from statistics | It is unverified (see Data Quality → unconfirmed outcomes) or has no net P&L. |
| `HINDSIGHT_PROTECTED` | Working as intended: use `add_journal_note` or `record_outcome_review`. |
| `IDEMPOTENCY_CONFLICT` | A `request_id` was reused for a different call. Generate a new one. |

## Status matrix

| Capability | Implemented | Tested | Deployed | Blocked on |
| --- | --- | --- | --- | --- |
| Domain schema, lifecycle, append-only trades, provenance | ✓ | ✓ SQL acceptance | — | Approval to migrate |
| Dispatcher: idempotency, audit, completeness, next question | ✓ | ✓ SQL + e2e | — | Approval to migrate |
| v2 tool gateway (63 tools, closed schemas, typed errors) | ✓ | ✓ Node + e2e | — | Edge Function + Sites deploy |
| Chart reconstruction spec + renderer | ✓ | ✓ Node + Python | — | Deploy |
| Image receipts (sha256, role) | ✓ | ✓ synthetic bytes | — | Deploy |
| Native ChatGPT attachment-byte transfer | n/a | ✗ | — | Needs a live chat test after deploy |
| Prop-firm rules and snapshots | ✓ | ✓ SQL | — | Deploy; firm rules must be confirmed by the user |
| Behaviour, forward testing, lessons | ✓ | ✓ SQL + views | — | Deploy |
| Research: hypothetical, R and ATR ladders, MAE/MFE | ✓ | ✓ SQL | — | Candle data must be imported |
| Streamlit T-Journal pages (10) | ✓ | ✓ AppTest on real data | — | Merge + redeploy |
| v1 → v2 backfill | ✓ | ✓ SQL | — | Approval to migrate |
| Broker import (fills from statements) | — | — | — | Not built: needs sample statements |
