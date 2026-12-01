"""Command Centre: what needs attention now."""

import streamlit as st

from src.ui import section_label
from views.tj_common import STATE_LABELS, frame, guarded, journal, money, num, prov, short


def render():
    section_label("Command Centre")
    st.header("Today in your journal")
    j = journal()
    with guarded("load the command centre"):
        profile = j.profile()
        positions = j.open_positions()
        quality = j.data_quality()
        perf = j.performance()

    c1, c2, c3, c4 = st.columns(4)
    c1.metric("Open positions", profile["open_positions"])
    c2.metric("Cases needing answers", profile["cases_needing_clarification"])
    c3.metric("Pending screenshots", len(quality.get("pending_evidence") or []))
    groups = perf.get("groups") or []
    c4.metric("Verified closed trades", sum(g["trades"] for g in groups))

    section_label("Open positions")
    if not positions:
        st.caption("No open positions. Executions are recorded only after you confirm them in ChatGPT.")
    for t in positions:
        p = t.get("provenance") or {}
        with st.container(border=True):
            a, b, c, d = st.columns([2, 1, 1, 1])
            a.markdown(f"**{t['symbol']} {t['direction']}** · {t['execution_status'].replace('_', ' ')}")
            a.caption(f"Trade {short(t['id'])} · opened {t.get('opened_at') or 'time unknown'}")
            b.metric("Entry", num(t.get("avg_entry_price"), 5))
            c.metric("Current stop", num(t.get("current_stop"), 5),
                     help=f"Initial stop {num(t.get('initial_stop'), 5)} ({prov(p.get('initial_stop'))}) is preserved.")
            d.metric("Target", num(t.get("current_target"), 5))
            if t.get("avg_entry_price") is None or t.get("initial_stop") is None:
                st.warning("Missing entry price or initial stop: R cannot be calculated yet. Answer the open question in ChatGPT.")

    section_label("Performance by currency (verified trades only)")
    if groups:
        st.dataframe(frame([{ "currency": g["currency"], "trades": g["trades"], "win rate": num(g["win_rate"] * 100, 1, "%"),
                              "net P&L": money(g["net_pnl"], g["currency"]), "average R": num(g.get("average_r")),
                              "max drawdown": money((g.get("series") or {}).get("max_drawdown"), g["currency"]),
                              "sample": g.get("sample_warning") or ""} for g in groups]),
                     hide_index=True, use_container_width=True)
    else:
        st.caption("No verified closed trades yet. Trades count as verified once their net P&L is confirmed.")
    cov = perf.get("data_coverage") or {}
    if cov.get("excluded_unverified"):
        st.caption(f"{cov['excluded_unverified']} closed trade(s) are excluded because their P&L is not confirmed.")

    section_label("Needs your attention")
    rows = []
    for c in quality.get("cases_with_open_questions") or []:
        rows.append({"case": c["title"], "issue": "Open question", "detail": c.get("question")})
    for c in quality.get("cases_with_conflicts") or []:
        rows.append({"case": c["title"], "issue": "Conflict", "detail": c.get("question")})
    for e in quality.get("pending_evidence") or []:
        rows.append({"case": short(e["case_id"]), "issue": "Screenshot not stored yet", "detail": e["role"]})
    if rows:
        st.dataframe(frame(rows), hide_index=True, use_container_width=True)
    else:
        st.caption("Nothing waiting on you.")

    section_label("Recent cases")
    st.dataframe(frame([{**c, "lifecycle_state": STATE_LABELS.get(c["lifecycle_state"], c["lifecycle_state"])}
                        for c in profile.get("recent_cases") or []], ["title", "symbol", "lifecycle_state", "last_activity_at"]),
                 hide_index=True, use_container_width=True)
