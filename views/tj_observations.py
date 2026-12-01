"""Observations & forward testing: sealed pre-trade analyses and how they played out."""

import streamlit as st

from src.ui import section_label
from views.tj_common import frame, guarded, journal, num, pct


def render():
    section_label("Observations")
    st.header("Forward testing")
    st.caption("Analyses are sealed when recorded. Outcome reviews are added later and never rewrite the original prediction.")
    j = journal()
    with guarded("load observations"):
        obs = j.rows("journal_observations", order="sealed_at", limit=500)
        evals = j.rows("journal_forward_evaluations", limit=1000)
        stats = j.forward_stats()

    d = stats.get("directional") or {}
    ci = d.get("ci95") or {}
    c = st.columns(4)
    c[0].metric("Sealed analyses", len(obs))
    c[1].metric("Reviewed", stats.get("evaluations", 0))
    c[2].metric("Directional accuracy", pct(d.get("accuracy")),
                help=f"95% interval {num((ci.get('low') or 0) * 100, 1)}–{num((ci.get('high') or 0) * 100, 1)}%" if ci else None)
    c[3].metric("Unreviewed", max(0, len(obs) - len({e['observation_id'] for e in evals})))
    st.caption(stats.get("note", ""))

    by_obs = {}
    for e in evals:
        by_obs.setdefault(e["observation_id"], []).append(e)
    rows = []
    for o in obs:
        ev = (by_obs.get(o["id"]) or [None])[0]
        rows.append({
            "sealed": o["sealed_at"], "timeframe": o.get("visible_timeframe"), "your bias": o.get("user_bias"),
            "AI bias": o.get("ai_bias"), "setup": o.get("setup_class"), "scenarios": len(o.get("scenarios") or []),
            "direction result": ev["directional_result"] if ev else "not reviewed",
            "hypothetical": ev["hypothetical_outcome"] if ev else "—",
        })
    section_label("Analyses")
    st.dataframe(frame(rows), hide_index=True, use_container_width=True)

    section_label("Your bias vs AI bias")
    agree = [r for r in rows if r["your bias"] and r["AI bias"]]
    if agree:
        same = sum(1 for r in agree if r["your bias"] == r["AI bias"])
        st.write(f"You and the AI agreed on {same} of {len(agree)} analyses where both were recorded.")
    else:
        st.caption("Bias split is recorded when ChatGPT stores both your view and its own.")
    if stats.get("hypothetical_outcomes"):
        st.bar_chart(stats["hypothetical_outcomes"])
