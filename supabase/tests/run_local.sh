#!/usr/bin/env bash
# Build a throwaway database, apply every migration in order, then run the SQL
# test files. Usage: PGHOST=/tmp/pg PGPORT=5433 PGUSER=postgres supabase/tests/run_local.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
db="${TJ_TEST_DB:-tj_test}"
psql -q -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $db" -c "create database $db" >/dev/null
run() { psql -q -X -v ON_ERROR_STOP=1 -d "$db" -f "$1" >/dev/null; }
run "$here/local/supabase_stub.sql"
for f in "$here"/../migrations/*.sql; do run "$f"; echo "applied $(basename "$f")"; done
for f in "$here"/*.sql; do
  psql -X -v ON_ERROR_STOP=1 -d "$db" -f "$f" -t -A | grep -E 'passed|NOTICE' || { echo "FAILED $(basename "$f")"; exit 1; }
done
