# Testing

All tests use synthetic data. None touch production.

## Local database

The database tests build a throwaway PostgreSQL database with a Supabase stub
(roles, `auth.users`, `auth.uid()`, storage tables), apply every migration in
order, and run each `supabase/tests/*.sql` file in a rolled-back transaction.

```sh
# PostgreSQL 15+ running locally, e.g. on a socket in /tmp/pg, port 5433
PGHOST=/tmp/pg PGPORT=5433 PGUSER=postgres supabase/tests/run_local.sh
```

| File | Covers |
| --- | --- |
| `journal_foundation.sql` | PR #4 v1 checks (ownership, revisions, currencies) |
| `tjournal_acceptance.sql` | The primary workflow (strategy → chart → setup → execution → question → breakeven → close → review), behaviour, prop-firm snapshot, research ladders and MAE/MFE, financial correctness, idempotency, hindsight protection, RLS and role checks |
| `tjournal_legacy_backfill.sql` | v1 entries become trades without invented values or double counting |
| `tjournal_streamlit_access.sql` | The Streamlit wrapper acts only for the signed-in user; anon has no access |

## Gateway (Node)

```sh
cd integrations/chatgpt
npm test                                                      # unit + security
TJ_E2E_DB=tj_test PGHOST=/tmp/pg PGPORT=5433 PGUSER=postgres npm test   # adds the end-to-end run
```

The end-to-end test drives the real gateway code (`createJournal`) against the
local database through a PostgREST-shaped shim.

## Python

```sh
pip install -r requirements-dev.txt
TJ_TEST_DSN="host=/tmp/pg port=5433 user=postgres dbname=tj_test" pytest
```

Without `TJ_TEST_DSN` the database and page tests are skipped and the pure tests
(statistics, candle parsing, chart rendering, legacy importer) still run.
`tests/test_tj_views.py` renders every T-Journal page with Streamlit's AppTest
against seeded data as a signed-in user.
