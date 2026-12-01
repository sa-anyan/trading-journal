"""Imports: market candles for research, plus the legacy TradingView importers."""

import streamlit as st

from src.tj.candles import parse_candles
from src.ui import section_label
from views.tj_common import guarded, journal


def _candles():
    st.caption("Candles power MAE/MFE, R ladders and ATR-buffer experiments. They are stored privately under your account "
               "and never used to create trades.")
    up = st.file_uploader("OHLC CSV (TradingView export or broker file)", type=["csv", "txt"])
    c1, c2, c3, c4 = st.columns(4)
    provider = c1.text_input("Provider label", "tradingview_export")
    symbol = c2.text_input("Symbol", placeholder="EURUSD")
    tf = c3.selectbox("Timeframe", ["1m", "3m", "5m", "15m", "1h", "4h", "1d"])
    tz = c4.text_input("Timezone of the times in the file", "UTC", help="Used only when the file's times have no offset.")
    if not up:
        return
    parsed = parse_candles(up.getvalue(), tz)
    st.write(f"{len(parsed['candles'])} valid candles from {parsed['rows']} rows.")
    for e in parsed["errors"][:20]:
        st.warning(e)
    if parsed["candles"]:
        st.caption(f"First {parsed['candles'][0]['ts']} · last {parsed['candles'][-1]['ts']} (UTC)")
    if parsed["candles"] and symbol and st.button("Import candles", type="primary"):
        with guarded("import candles"):
            r = journal().import_candles(provider, symbol, tf, parsed["candles"], tz)
        st.success(f"Stored {r['inserted']} candles; {r['skipped_existing']} already existed.")


def render():
    section_label("Imports")
    st.header("Imports")
    t1, t2, t3 = st.tabs(["Market candles", "Replay (legacy)", "Paper log (legacy)"])
    with t1:
        _candles()
    with t2:
        from views.import_replay import render as replay
        replay()
    with t3:
        from views.import_paper import render as paper
        paper()
