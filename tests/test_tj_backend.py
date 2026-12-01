"""The Streamlit data path: owner-scoped reads and tool calls as the signed-in user."""

import pytest

from src.tj.backend import JournalError, PgBackend, Query
from src.tj.repo import Journal
from tests.conftest import make_user, seed_closed_trade


def test_tool_calls_act_only_for_the_signed_in_user(dsn, journal):
    case_id, trade_id = seed_closed_trade(journal)
    assert journal.rows("journal_trades", eq={"id": trade_id})[0]["execution_status"] == "closed"

    other = Journal(PgBackend(dsn, make_user(dsn)))
    assert other.rows("journal_trades") == []
    assert other.rows("journal_entries") == []
    with pytest.raises(JournalError) as e:
        other.case(case_id)
    assert e.value.code == "NOT_FOUND"


def test_arguments_cannot_choose_an_owner(dsn, journal, user):
    other = make_user(dsn)
    with pytest.raises(JournalError) as e:
        journal.tool("get_journal_profile", {"owner_id": other})
    assert e.value.code == "INVALID_ARGUMENTS"


def test_unreadable_tables_are_refused_before_a_query():
    b = PgBackend("host=invalid", "00000000-0000-4000-8000-000000000001")
    with pytest.raises(JournalError):
        b.rows(Query("journal_idempotency"))
    with pytest.raises(JournalError):
        b.rows(Query("journal_audit_log"))


def test_retries_are_idempotent_and_conflicts_are_typed(journal):
    args = {"title": "Retry", "symbol": "GBPUSD"}
    a = journal.tool("create_journal_case", args, "rk-1")
    b = journal.tool("create_journal_case", args, "rk-1")
    assert b["duplicate"] is True and b["record_id"] == a["record_id"]
    with pytest.raises(JournalError) as e:
        journal.tool("create_journal_case", {"title": "Different"}, "rk-1")
    assert e.value.code == "IDEMPOTENCY_CONFLICT"


def test_case_bundle_and_verified_performance(journal):
    case_id, trade_id = seed_closed_trade(journal)
    b = journal.case_bundle(case_id)
    assert b["case"]["lifecycle_state"] == "closed"
    assert [e["event_type"] for e in b["events"][trade_id]] == ["entry_fill", "close"]
    perf = journal.performance()
    assert perf["groups"][0]["currency"] == "USD"
    assert perf["groups"][0]["net_pnl"] == 400
    closed = journal.closed_trades()
    assert closed[0]["calculations"]["metrics"]["realised_r"] == 2
    assert closed[0]["calculations"]["verified_stats_eligible"] is True


def test_candle_import_is_chunked_and_idempotent_per_candle(journal):
    candles = [{"ts": f"2026-11-20T09:{m:02d}:00+00:00", "open": 1.1, "high": 1.101, "low": 1.099, "close": 1.1005}
               for m in range(0, 60, 3)]
    r = journal.import_candles("csv_test", "EUR/USD", "3m", candles, chunk=7)
    assert r == {"inserted": 20, "skipped_existing": 0}
    again = journal.import_candles("csv_test", "EURUSD", "3m", candles, chunk=7)
    assert again == {"inserted": 0, "skipped_existing": 20}
