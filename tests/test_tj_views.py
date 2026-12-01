"""Every T-Journal page renders against real data without errors.

Runs each view in Streamlit's AppTest harness against the local database,
signed in as a seeded user (row-level security applies).
"""

import os

import pytest
from streamlit.testing.v1 import AppTest

from tests.conftest import seed_closed_trade

VIEWS = ["tj_command", "tj_observations", "tj_journal", "tj_strategy", "tj_research", "tj_psychology",
         "tj_accounts", "tj_lessons", "tj_quality", "tj_imports"]


@pytest.fixture
def seeded(journal, user):
    j = journal
    sv = j.tool("create_strategy_draft", {"name": "MTF Trendlines", "original_explanation": "I trade 15M and 1H trendlines.",
                                          "rules": {"defaults": {"target_r": 2}, "rules": [
                                              {"id": "t", "category": "target", "text": "Fixed 2R", "required": True,
                                               "kind": "quantitative", "definition_status": "agreed"}]}}, mutating=True)
    j.tool("lock_strategy_version", {"version_id": sv["record_id"], "expected_revision": 1}, mutating=True)
    for i, pnl in enumerate([400, -200, 400, -200, 400, 400]):
        case_id, trade_id = seed_closed_trade(j, pnl=pnl, exit_=1.104 if pnl > 0 else 1.098, when=f"2026-11-{10 + i}T09:00:00Z")
    watch = j.tool("create_journal_case", {"title": "GBPUSD watch", "symbol": "GBPUSD"}, mutating=True)["record_id"]
    obs = j.tool("add_market_observation", {"entry_id": watch, "directional_bias": "bullish", "user_bias": "bullish", "ai_bias": "neutral",
                                            "scenarios": [{"id": "s1", "direction": "long", "trigger": "3M retest"}],
                                            "trendlines": [{"id": "t1", "origin_timeframe": "15m"}], "user_reasoning": "Retest of 15M line."},
                 mutating=True)
    j.tool("record_outcome_review", {"observation_id": obs["record_id"], "directional_result": "correct",
                                     "scenario_results": [{"scenario_id": "s1", "status": "triggered", "target_reached": True}]}, mutating=True)
    j.tool("save_chart_reconstruction", {"entry_id": case_id, "accuracy_class": "approximate_from_image",
                                         "spec": {"accuracy_class": "approximate_from_image", "price_path": [[0, 0.2], [1, 0.6]],
                                                  "trendlines": [{"id": "t1", "origin_timeframe": "15m", "points": [[0, 0.1], [1, 0.5]]}]}},
           mutating=True)
    j.tool("record_behaviour", {"entry_id": case_id, "category": "good_discipline", "status": "user_confirmed",
                                "user_statement": "Waited for the retest."}, mutating=True)
    acc = j.accounts()[0]
    j.tool("add_account_snapshot", {"account_id": acc["id"], "currency": "USD", "balance": 11000, "equity": 11050,
                                    "provenance": {"balance": "screenshot_visible", "equity": "screenshot_visible"}}, mutating=True)
    j.tool("create_lesson", {"description": "Retests beat first touches.", "confidence": "low"}, mutating=True)
    j.tool("create_experiment", {"title": "2R vs 3R", "hypothesis": "2R has higher expectancy", "method": "hypothetical_expectancy",
                                 "assumptions": {"variants": [{"win_rate": 0.45, "reward_r": 2}, {"win_rate": 0.33, "reward_r": 3}]}},
           mutating=True)
    return user


@pytest.mark.parametrize("view", VIEWS)
def test_view_renders(dsn, seeded, view, monkeypatch, tmp_path):
    monkeypatch.setenv("TJ_PG_DSN", dsn)
    # The legacy importers (Imports page) use their own database; keep it out of the repo.
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{tmp_path / 'legacy.db'}")
    setup = "from src.db import init_db\ninit_db()\n" if view == "tj_imports" else ""
    at = AppTest.from_string(f"{setup}from views.{view} import render\nrender()", default_timeout=30)
    at.session_state["auth_user_id"] = seeded
    at.run()
    assert not at.exception, [e.value for e in at.exception]
    assert not at.error, [e.value for e in at.error]


def test_command_centre_numbers_come_from_the_journal(dsn, seeded, monkeypatch):
    monkeypatch.setenv("TJ_PG_DSN", dsn)
    at = AppTest.from_string("from views.tj_command import render\nrender()", default_timeout=30)
    at.session_state["auth_user_id"] = seeded
    at.run()
    metrics = {m.label: m.value for m in at.metric}
    assert metrics["Verified closed trades"] == "6"
    assert metrics["Open positions"] == "0"


def test_hypothetical_experiment_is_labelled(dsn, seeded, monkeypatch):
    monkeypatch.setenv("TJ_PG_DSN", dsn)
    at = AppTest.from_string("from views.tj_research import render\nrender()", default_timeout=30)
    at.session_state["auth_user_id"] = seeded
    at.run()
    at.button[0].click().run()
    assert not at.exception
    assert any("HYPOTHETICAL" in w.value for w in at.warning)


def test_views_require_a_session(monkeypatch):
    monkeypatch.delenv("TJ_PG_DSN", raising=False)
    at = AppTest.from_string("from views.tj_command import render\nrender()", default_timeout=30)
    at.run()
    assert at.error and "Sign in" in at.error[0].value


os.environ.setdefault("STREAMLIT_BROWSER_GATHER_USAGE_STATS", "false")


def test_app_navigation_lists_every_page(dsn, seeded, monkeypatch, tmp_path):
    monkeypatch.setenv("TJ_PG_DSN", dsn)
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{tmp_path / 'legacy.db'}")
    script = ("import src.auth as a\na.require_auth = lambda: True\na.current_user_email = lambda: 'test'\n"
              "exec(open('app.py').read())")
    at = AppTest.from_string(script, default_timeout=30)
    at.session_state["auth_user_id"] = seeded
    at.run()
    assert not at.exception, [e.value for e in at.exception]
    pages = at.sidebar.radio[1].options
    assert pages[0].endswith("Command Centre") and len(pages) == 10
    at.sidebar.radio[0].set_value("Legacy replay lab").run()
    assert not at.exception, [e.value for e in at.exception]
