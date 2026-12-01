"""Data Quality: everything the journal cannot calculate yet, and why."""

import streamlit as st

from src.ui import section_label
from views.tj_common import frame, guarded, journal

SECTIONS = [
    ("trades_missing_entry_price", "Trades without an actual entry price", "R and P&L cannot be calculated."),
    ("trades_missing_initial_stop", "Trades without an initial stop", "Initial risk and R are unknown."),
    ("trades_missing_initial_risk", "Closed trades without initial risk amount", "Realised R cannot be verified."),
    ("unconfirmed_outcomes", "Closed trades with unconfirmed P&L", "Excluded from verified statistics."),
    ("cases_with_conflicts", "Cases with conflicting facts", "Resolve before relying on them."),
    ("cases_with_open_questions", "Cases with open questions", "ChatGPT will ask these one at a time."),
    ("pending_evidence", "Screenshots requested but not stored", "Upload them through the private upload page."),
    ("cases_without_original_image", "Cases without the original chart", "Optional, but needed to audit the analysis."),
    ("duplicate_candidates", "Possible duplicate trades", "Same symbol and direction within 10 minutes in different cases."),
]


def render():
    section_label("Data Quality")
    st.header("Data quality")
    j = journal()
    with guarded("load the data quality report"):
        q = j.data_quality()
    st.caption(q.get("note", ""))
    total = sum(len(q.get(k) or []) for k, _, _ in SECTIONS)
    st.metric("Open items", total)
    for key, title, why in SECTIONS:
        items = q.get(key) or []
        with st.expander(f"{title} ({len(items)})", expanded=bool(items) and key in ("cases_with_conflicts", "unconfirmed_outcomes")):
            st.caption(why)
            if items:
                st.dataframe(frame(items), hide_index=True, use_container_width=True)
    st.caption(f"Closed trades without stored market data (needed for MAE/MFE and ladders): {q.get('closed_trades_without_market_data', 0)}")
