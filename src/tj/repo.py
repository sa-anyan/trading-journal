"""Read models for the T-Journal views.

All numbers shown in the app come from the database (stored facts or values
the journal's own functions calculated). Nothing here computes performance;
statistics are requested from ``get_performance`` and friends.
"""

from __future__ import annotations

from collections import defaultdict

from .backend import JournalError, Query, new_request_id

OPEN = ("open", "partially_closed")


class Journal:
    def __init__(self, backend):
        self.b = backend

    # ----- raw access -------------------------------------------------------
    def rows(self, table, **kw):
        return self.b.rows(Query(table, **kw))

    def tool(self, name, args=None, request_id=None, mutating=False):
        if mutating and not request_id:
            request_id = new_request_id()
        return self.b.tool(name, args or {}, request_id)

    def signed_url(self, path, seconds=300):
        return self.b.signed_url(path, seconds)

    # ----- command centre ---------------------------------------------------
    def profile(self):
        return self.tool("get_journal_profile")["data"]

    def open_positions(self):
        return self.rows("journal_trades", in_={"execution_status": OPEN}, order="opened_at")

    def recent_cases(self, limit=25):
        return self.rows("journal_entries", order="last_activity_at", limit=limit)

    def pending_evidence(self):
        return self.rows("journal_evidence_requests", eq={"status": "pending"})

    def data_quality(self):
        return self.tool("get_data_quality_report")["data"]

    # ----- cases ------------------------------------------------------------
    def case(self, entry_id):
        return self.tool("get_journal_case", {"entry_id": entry_id})["data"]

    def case_bundle(self, entry_id):
        """Everything shown on the case page, read through row-level security."""
        eq = {"entry_id": entry_id}
        trades = self.rows("journal_trades", eq=eq, order="created_at", desc=False)
        events = self.rows("journal_trade_events", in_={"trade_id": [t["id"] for t in trades]}, order="seq", desc=False) if trades else []
        by_trade = defaultdict(list)
        for e in events:
            by_trade[e["trade_id"]].append(e)
        return {
            "case": next(iter(self.rows("journal_entries", eq={"id": entry_id}, limit=1)), None),
            "observations": self.rows("journal_observations", eq=eq, order="sealed_at", desc=False),
            "plans": self.rows("journal_trade_plans", eq=eq, order="created_at", desc=False),
            "trades": trades,
            "events": dict(by_trade),
            "attachments": self.rows("journal_attachments", eq=eq, order="created_at", desc=False),
            "reconstructions": self.rows("journal_reconstructions", eq=eq),
            "notes": self.rows("journal_analyses", eq=eq, order="created_at", desc=False),
            "reviews": self.rows("journal_forward_evaluations", eq=eq),
            "behaviour": self.rows("journal_behaviour_events", eq=eq),
            "evidence": self.rows("journal_evidence_requests", eq=eq),
            "assessment": self.tool("assess_completeness", {"entry_id": entry_id})["data"],
        }

    def search_cases(self, **filters):
        return self.tool("search_journal_cases", filters)["data"]

    # ----- trades & stats ---------------------------------------------------
    def trades(self, limit=2000):
        return self.rows("journal_trades", order="opened_at", limit=limit)

    def closed_trades(self, max_trades=2000, **filters):
        """Closed trades with the journal's own per-trade calculations (realised R etc.)."""
        out, offset = [], 0
        while offset is not None and len(out) < max_trades:
            page = self.tool("list_trades", {**filters, "status": ["closed"], "limit": 100, "offset": offset})["data"]
            out.extend(page["items"])
            offset = page.get("next_offset")
        return out

    def performance(self, **args):
        return self.tool("get_performance", args)["data"]

    def behaviour_stats(self, **args):
        return self.tool("get_behaviour_stats", args)["data"]

    def forward_stats(self, **args):
        return self.tool("get_forward_test_stats", args)["data"]

    def excursions(self, **args):
        return self.tool("get_excursion_analysis", args)["data"]

    # ----- strategies -------------------------------------------------------
    def strategies(self):
        return self.rows("journal_strategies", order="created_at")

    def strategy(self, name=None, version_id=None):
        args = {"name": name} if name else {"version_id": version_id}
        return self.tool("get_strategy", args)["data"]

    def compare_versions(self, a, b):
        return self.tool("compare_strategy_versions", {"version_a": a, "version_b": b})["data"]

    # ----- accounts ---------------------------------------------------------
    def accounts(self):
        return self.rows("journal_accounts", order="created_at", desc=False)

    def account_status(self, account_id):
        return self.tool("get_account_status", {"account_id": account_id})["data"]

    def snapshots(self, account_id):
        return self.rows("journal_account_snapshots", eq={"account_id": account_id}, order="captured_at")

    # ----- research ---------------------------------------------------------
    def experiments(self):
        return self.rows("journal_experiments", order="updated_at")

    def run_experiment(self, experiment_id):
        return self.tool("run_experiment", {"experiment_id": experiment_id}, mutating=True)

    def import_candles(self, provider, symbol, timeframe, candles, source_timezone="UTC", chunk=2000):
        """Store OHLC candles in chunks. Each chunk has its own request id."""
        inserted = skipped = 0
        for i in range(0, len(candles), chunk):
            r = self.tool("import_market_candles", {
                "provider": provider, "symbol": symbol, "timeframe": timeframe,
                "source_timezone": source_timezone, "candles": candles[i:i + chunk]}, mutating=True)
            inserted += r["data"]["inserted"]
            skipped += r["data"]["skipped_existing"]
        return {"inserted": inserted, "skipped_existing": skipped}

    # ----- lessons & behaviour ----------------------------------------------
    def lessons(self):
        return self.rows("journal_lessons")

    def behaviour_events(self):
        return self.rows("journal_behaviour_events")

    def playbook(self, **args):
        return self.tool("get_playbook", args)["data"]


__all__ = ["Journal", "JournalError", "OPEN"]
