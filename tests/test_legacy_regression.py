"""Regression tests for the legacy replay importer and analytics (unchanged by T-Journal).

All data here is synthetic.
"""

import io

import numpy as np
import pandas as pd

from src.analytics import calculate_r_multiple, metrics
from src.parser import human_duration, infer_symbol, parse_replay_csv

REPLAY = """Trade number,Type,Date and time,Signal,Price USD,Size (qty),Net PnL USD,Return %,Duration (bars)
1,Entry long,2026-04-27 09:00,Long,100,1,0,0,0
1,Exit long,2026-04-27 10:30,TP,110,1,10,10,6
2,Entry short,2026-04-28 09:00,Short,100,2,0,0,0
2,Exit short,2026-04-28 09:15,SL,105,2,-10,-5,1
3,Entry long,2026-04-29 09:00,Long,100,1,0,0,0
"""


def test_replay_parser_pairs_entries_and_exits_and_skips_open_trades():
    df = parse_replay_csv(io.StringIO(REPLAY), filename="Replay_Trading_Session_EURUSD_2026-04-27.csv")
    assert list(df.trade_number) == [1, 2]
    assert list(df.direction) == ["Long", "Short"]
    assert list(df.net_pnl) == [10, -10]
    assert df.symbol.unique().tolist() == ["EURUSD"]
    assert df.loc[0, "duration_seconds"] == 5400
    assert df.trade_uid.is_unique


def test_replay_parser_rejects_other_files():
    try:
        parse_replay_csv(io.StringIO("a,b\n1,2\n"))
    except ValueError as e:
        assert "Not a recognised TradingView Replay export" in str(e)
    else:
        raise AssertionError("expected ValueError")


def test_symbol_and_duration_helpers():
    assert infer_symbol("other.csv") == "UNKNOWN"
    assert human_duration(5400) == "1h 30m"
    assert human_duration(75) == "1m 15s"


def test_metrics_drawdown_counts_first_loss_from_zero():
    m = metrics(pd.DataFrame({"net_pnl": [-10, 20, -5], "return_pct": [0, 0, 0]}))
    assert m["Max drawdown"] == -10
    assert m["Net P&L"] == 5
    assert m["Profit factor"] == 20 / 15


def test_metrics_profit_factor_without_losses_is_infinite_in_legacy_view():
    # Legacy behaviour kept as-is; T-Journal reports this case as undefined instead.
    assert metrics(pd.DataFrame({"net_pnl": [1, 2], "return_pct": [0, 0]}))["Profit factor"] == np.inf


def test_price_based_r():
    assert calculate_r_multiple({"entry_price": 100, "exit_price": 110, "planned_stop_price": 95, "direction": "Long"}) == 2
    assert calculate_r_multiple({"entry_price": 100, "exit_price": 95, "planned_stop_price": 105, "direction": "Short"}) == 1
    assert np.isnan(calculate_r_multiple({"entry_price": 100, "exit_price": 110, "planned_stop_price": 101, "direction": "Long"}))
