"""Shared fixtures.

Database tests run against the throwaway local database built by
supabase/tests/run_local.sh and are skipped otherwise:

    PGHOST=/tmp/pg PGPORT=5433 PGUSER=postgres supabase/tests/run_local.sh
    TJ_TEST_DSN="host=/tmp/pg port=5433 user=postgres dbname=tj_test" pytest
"""

import os
import sys
import uuid
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


@pytest.fixture(scope="session")
def dsn():
    value = os.getenv("TJ_TEST_DSN")
    if not value:
        pytest.skip("set TJ_TEST_DSN to run database tests")
    return value


def make_user(dsn):
    import psycopg

    uid = str(uuid.uuid4())
    with psycopg.connect(dsn) as conn:
        conn.execute("insert into auth.users(id, email, email_confirmed_at) values (%s, %s, now())",
                     (uid, f"py-{uid}@example.invalid"))
    return uid


@pytest.fixture
def user(dsn):
    return make_user(dsn)


@pytest.fixture
def journal(dsn, user):
    from src.tj.backend import PgBackend
    from src.tj.repo import Journal

    return Journal(PgBackend(dsn, user))


def seed_closed_trade(j, *, symbol="EURUSD", pnl=400, risk=200, entry=1.1, stop=1.098, exit_=1.104, when="2026-11-20T09:00:00Z"):
    """Record a full trade through the same tools ChatGPT uses."""
    acc = None
    accounts = j.accounts()
    if not accounts:
        acc = j.tool("create_trading_account", {"name": "Demo", "account_type": "demo", "currency": "USD", "initial_capital": 10000}, mutating=True)
    case = j.tool("create_journal_case", {"title": f"{symbol} setup", "symbol": symbol}, mutating=True)
    t = j.tool("confirm_execution", {"entry_id": case["record_id"], "direction": "long",
                                     "confirmation": {"source": "user_confirmed", "statement": "I have executed."},
                                     "fill": {"price": entry, "quantity": 1, "occurred_at": when,
                                              "provenance": {"price": "user_confirmed", "quantity": "user_confirmed"}},
                                     "initial_stop": stop, "initial_risk_amount": risk,
                                     "provenance": {"initial_stop": "user_confirmed", "initial_risk_amount": "user_confirmed"}},
               mutating=True)
    closed = j.tool("close_trade", {"trade_id": t["record_id"], "price": exit_, "net_pnl": pnl, "pnl_currency": "USD",
                                    "provenance": {"price": "user_confirmed", "net_pnl": "user_confirmed"}}, mutating=True)
    return case["record_id"], closed["record_id"]
