"""Psychology: recorded behaviour, adherence and loss classification.

Categories describe what was recorded. Nothing here diagnoses or infers
emotions; AI-suggested items are labelled as such.
"""

import pandas as pd
import streamlit as st

from src.ui import section_label
from views.tj_common import frame, guarded, journal, money


def render():
    section_label("Psychology")
    st.header("Behaviour and execution")
    j = journal()
    with guarded("load behaviour"):
        s = j.behaviour_stats()
        events = j.behaviour_events()
    st.caption(s.get("note", ""))

    cats = s.get("categories") or []
    if cats:
        df = pd.DataFrame([{"category": c["category"].replace("_", " "), "you confirmed": c["user_confirmed"],
                            "AI suggested": c["ai_inferred"], "last seen": c["last_seen"],
                            "verified cost": ", ".join(money(v, k) for k, v in (c.get("verified_financial_impact") or {}).items()) or "—",
                            "your preventative actions": "; ".join(c.get("preventative_actions") or [])} for c in cats])
        st.dataframe(df, hide_index=True, use_container_width=True)
        st.bar_chart(df.set_index("category")[["you confirmed", "AI suggested"]])
    else:
        st.info("No behaviour recorded yet. Tell ChatGPT what happened in your own words and it will log it.")

    section_label("Losses: system vs execution")
    lc = s.get("loss_classification") or []
    if lc:
        st.dataframe(frame([{"classification": x["classification"].replace("_", " "), "currency": x["currency"],
                             "trades": x["trades"], "net": money(x["net_pnl"], x["currency"])} for x in lc]),
                     hide_index=True, use_container_width=True)
        st.caption("A loss with the plan followed is a system loss: the strategy's cost of doing business, not a mistake.")
    else:
        st.caption("No verified losing trades yet.")

    section_label("Plan adherence by month")
    adh = s.get("adherence_by_month") or []
    if adh:
        st.bar_chart(pd.DataFrame(adh).set_index("month"))

    section_label("Recent entries")
    st.dataframe(frame(events, ["occurred_at", "category", "status", "user_statement", "ai_interpretation", "preventative_action"]),
                 hide_index=True, use_container_width=True)
