"""Pure functions: resampling statistics, candle parsing and chart rendering."""

import math

import pytest

from src.tj import stats
from src.tj.candles import parse_candles
from src.tj.chart import TIMEFRAME_COLOURS, render_spec


def test_bootstrap_is_reproducible_and_brackets_the_mean():
    r = [2, -1, -1, 2, -1, 2, 2, -1, -1, 2]
    a, b = stats.bootstrap_mean_ci(r), stats.bootstrap_mean_ci(r)
    assert a == b
    assert a["mean"] == pytest.approx(0.5)
    assert a["low"] < 0.5 < a["high"]


def test_bootstrap_refuses_tiny_samples():
    assert stats.bootstrap_mean_ci([1])["low"] is None


def test_max_drawdown_starts_from_zero_baseline():
    assert stats.max_drawdown([-1, -1, 2]) == 2
    assert stats.max_drawdown([1, 2, -1, -2, 3]) == 3
    assert stats.max_drawdown([1, 1]) == 0


def test_monte_carlo_with_only_losses_is_certainly_negative():
    mc = stats.monte_carlo([-1] * 10, horizon=20, sims=200)
    assert mc["probability_total_negative"] == 1
    assert mc["max_drawdown_r_percentiles"]["p50"] == 20
    assert "not a forecast" in mc["caveat"]


def test_risk_of_ruin_bounds():
    assert stats.risk_of_ruin([2] * 10, 0.01, 0.1, sims=200)["probability_of_ruin"] == 0
    assert stats.risk_of_ruin([-1] * 10, 0.01, 0.1, horizon=50, sims=200)["probability_of_ruin"] == 1
    # 10 straight 1% losses compound to ~9.56%, so a 10% limit is not reached in 10 trades.
    assert stats.risk_of_ruin([-1] * 10, 0.01, 0.1, horizon=10, sims=50)["probability_of_ruin"] == 0
    with pytest.raises(ValueError):
        stats.risk_of_ruin([1] * 10, 1.5, 0.1)


def test_candles_convert_to_utc_and_reject_bad_rows():
    csv = ("time,open,high,low,close,Volume\n"
           "2026-11-20 10:00,1.1,1.2,1.0,1.15,5\n"
           "2026-11-20 10:03,1.1,1.05,1.0,1.02,5\n"   # high below open
           "2026-11-20 10:00,1.1,1.2,1.0,1.15,5\n"     # duplicate
           "2026-11-20 10:06,x,1.2,1.0,1.1,5\n")
    p = parse_candles(csv, "Europe/London")
    assert len(p["candles"]) == 1
    assert p["candles"][0]["ts"] == "2026-11-20T10:00:00+00:00"  # London is UTC in November
    assert p["candles"][0]["volume"] == 5
    assert any("invalid OHLC" in e for e in p["errors"])
    assert any("duplicate" in e for e in p["errors"])
    assert any("non-numeric" in e for e in p["errors"])

    ny = parse_candles("time,open,high,low,close\n2026-11-20 09:30,1,2,0.5,1.5\n", "America/New_York")
    assert ny["candles"][0]["ts"] == "2026-11-20T14:30:00+00:00"
    unix = parse_candles("time,open,high,low,close\n1763629200,1,2,0.5,1.5\n")
    assert unix["candles"][0]["ts"].endswith("+00:00")


def test_candles_missing_columns():
    p = parse_candles("time,price\n2026-11-20,1\n")
    assert p["candles"] == [] and "Missing column" in p["errors"][0]


def test_reconstruction_render_labels_accuracy_and_colours_by_origin_timeframe():
    spec = {"accuracy_class": "approximate_from_image", "price_path": [[0, 0.2], [0.5, 0.6], [1, 0.4]],
            "trendlines": [{"id": "a", "origin_timeframe": "15m", "points": [[0, 0.7], [1, 0.3]]},
                           {"id": "b", "origin_timeframe": "unknown", "points": [[0, 0.1], [1, 0.3]]}],
            "positions": [{"direction": "long", "basis": "planned", "entry": 0.4, "stop": 0.3, "target": 0.6}],
            "levels": [{"y": 0.5, "kind": "resistance"}], "markers": [{"kind": "breakout", "x": 0.5, "y": 0.6}]}
    fig = render_spec(spec, "EURUSD")
    assert "values are not market data" in fig.layout.title.text
    colours = {t.name: t.line.color for t in fig.data if t.name and "trendline" in t.name}
    assert colours["15m trendline"] == TIMEFRAME_COLOURS["15m"]
    assert colours["unknown trendline"] == TIMEFRAME_COLOURS["unknown"]
    assert fig.layout.yaxis.showticklabels is False  # no fake price axis on a schematic
    assert any(s.line.dash == "dash" for s in fig.layout.shapes)  # planned position is dashed
    light = render_spec(spec, theme="light")
    assert light.layout.plot_bgcolor == "white"


def test_calibrated_reconstruction_shows_a_price_axis():
    fig = render_spec({"accuracy_class": "calibrated", "price_path": [[0, 1.1], [1, 1.2]]})
    assert fig.layout.yaxis.showticklabels is True
    assert not math.isnan(len(fig.data))
