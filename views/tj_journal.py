"""Trade Journal: cases with their full, append-only history."""

import json

import streamlit as st

from src.tj.backend import new_request_id
from src.tj.chart import render_spec
from src.ui import section_label
from views.tj_common import STATE_LABELS, frame, guarded, journal, money, num, prov, short


def _case_picker(j):
    c1, c2, c3 = st.columns([2, 1, 1])
    query = c1.text_input("Search cases", placeholder="title, notes or reasoning")
    symbol = c2.text_input("Symbol", placeholder="EURUSD")
    states = c3.multiselect("Lifecycle", list(STATE_LABELS), format_func=STATE_LABELS.get)
    args = {"limit": 100}
    if query:
        args["query"] = query
    if symbol:
        args["symbol"] = symbol
    if states:
        args["lifecycle_states"] = states
    with guarded("search cases"):
        found = j.search_cases(**args)
    cases = found.get("items") or []
    if not cases:
        st.info("No cases match. Cases are created from ChatGPT when you share a chart or describe a setup.")
        return None
    labels = {c["id"]: f"{c.get('title')} · {c.get('symbol') or '—'} · {STATE_LABELS.get(c.get('lifecycle_state'), c.get('lifecycle_state'))}"
              for c in cases}
    return st.selectbox("Case", list(labels), format_func=labels.get)


def _images(j, b):
    originals = [a for a in b["attachments"] if a.get("role") in (None, "original_chart", "execution_chart", "outcome_chart",
                                                                 "broker_screenshot", "position_screenshot", "account_dashboard")]
    recon = b["reconstructions"][0] if b["reconstructions"] else None
    left, right = st.columns(2)
    with left:
        st.markdown("**Original screenshot**")
        if not originals:
            st.caption("No original image stored for this case.")
        for a in originals[:3]:
            url = j.signed_url(a["object_path"])
            if url:
                st.image(url, caption=f"{a.get('role') or 'chart'} · sha256 {str(a.get('sha256') or '')[:12]}…")
            else:
                st.caption(f"{a['filename']} is stored privately (sha256 {str(a.get('sha256') or '—')[:12]}…).")
    with right:
        st.markdown("**Reconstruction**")
        if recon:
            st.plotly_chart(render_spec(recon["spec"]), use_container_width=True)
            st.caption(f"{recon['accuracy_class'].replace('_', ' ')} · method {recon['method']}")
        else:
            st.caption("No reconstruction saved.")


def _trade(j, t, events):
    p = t.get("provenance") or {}
    ccy = t.get("pnl_currency")
    with st.container(border=True):
        st.markdown(f"**{t['symbol']} {t['direction']}** · {t['execution_status'].replace('_', ' ')} · trade {short(t['id'])}"
                    + (" · migrated from v1" if t.get("legacy_entry_id") else ""))
        c = st.columns(6)
        c[0].metric("Avg entry", num(t.get("avg_entry_price"), 5))
        c[1].metric("Initial stop", num(t.get("initial_stop"), 5), help=prov(p.get("initial_stop")))
        c[2].metric("Current stop", num(t.get("current_stop"), 5))
        c[3].metric("Avg exit", num(t.get("avg_exit_price"), 5))
        c[4].metric("Net P&L", money(t.get("realised_net_pnl"), ccy), help=f"source: {prov(t.get('realised_pnl_source'))}")
        c[5].metric("Reported R", num(t.get("user_reported_r")), help="What you said, not verified realised R.")
        st.caption(f"Execution confirmed by: {prov(t['confirmation_source'])} — “{t.get('confirmation_statement') or ''}”")
        rows = [{"#": e["seq"], "event": e["event_type"].replace("_", " "), "time": e.get("occurred_at") or "unknown",
                 "price": e.get("price"), "qty": e.get("quantity"), "new value": e.get("new_value"),
                 "net P&L": e.get("net_pnl"), "provenance": ", ".join(f"{k}: {prov(v)}" for k, v in (e.get("provenance") or {}).items()),
                 "statement": e.get("user_statement") or e.get("reason")} for e in events]
        st.dataframe(frame(rows), hide_index=True, use_container_width=True)

        with st.expander("Review this trade"):
            with st.form(f"review_{t['id']}"):
                adherence = st.selectbox("Did you follow the plan?", ["followed", "partially_followed", "deviated", "unknown"],
                                         index=["followed", "partially_followed", "deviated", "unknown"].index(t.get("adherence") or "unknown"))
                notes = st.text_area("Review notes", value=t.get("review_notes") or "")
                if st.form_submit_button("Save review"):
                    key = st.session_state.setdefault(f"rk_review_{t['id']}_{t['revision']}", new_request_id())
                    with guarded("save the review"):
                        r = j.tool("review_trade", {"trade_id": t["id"], "expected_revision": t["revision"],
                                                    "adherence": adherence, "review_notes": notes}, key)
                    st.success(f"Review stored on trade {short(r['record_id'])}.")
                    st.rerun()


def render():
    section_label("Trade Journal")
    st.header("Cases")
    j = journal()
    entry_id = _case_picker(j)
    if not entry_id:
        return
    with guarded("load the case"):
        b = j.case_bundle(entry_id)
    case = b["case"]
    st.subheader(case["title"])
    st.caption(f"{case.get('symbol') or '—'} · {STATE_LABELS.get(case['lifecycle_state'], case['lifecycle_state'])}"
               f" · revision {case['revision']} · last activity {case.get('last_activity_at')}")

    a = b["assessment"]
    if a.get("next_question"):
        q = a["next_question"]
        st.info(f"**Next question:** {q.get('question')}  \n_{q.get('reason', '')}_")
    for conflict in a.get("conflicts") or []:
        st.warning(f"Conflict: {conflict.get('description') or json.dumps(conflict)}")

    tab_names = ["Chart", "Analysis", "Plan", "Trades", "Outcome & behaviour", "Completeness"]
    t_chart, t_obs, t_plan, t_trades, t_review, t_quality = st.tabs(tab_names)
    with t_chart:
        _images(j, b)
    with t_obs:
        if not b["observations"]:
            st.caption("No sealed pre-trade analysis.")
        for o in b["observations"]:
            with st.container(border=True):
                st.markdown(f"**Sealed {o['sealed_at']}** · visible timeframe {o.get('visible_timeframe') or 'unknown'}")
                c = st.columns(3)
                c[0].metric("Your bias", o.get("user_bias") or "—")
                c[1].metric("AI bias", o.get("ai_bias") or "—")
                c[2].metric("Recorded bias", o["directional_bias"])
                if o.get("user_reasoning"):
                    st.markdown(f"> {o['user_reasoning']}")
                if o.get("ai_interpretation"):
                    st.caption(f"AI interpretation: {o['ai_interpretation']}")
                if o.get("trendlines"):
                    st.dataframe(frame(o["trendlines"]), hide_index=True, use_container_width=True)
                if o.get("scenarios"):
                    st.dataframe(frame(o["scenarios"]), hide_index=True, use_container_width=True)
        later = [n for n in b["notes"] if n.get("phase") in ("in_trade", "post_trade", "retrospective")]
        if later:
            section_label("Later notes (never rewrite the sealed analysis)")
            st.dataframe(frame(later, ["created_at", "phase", "kind", "user_text", "summary"]), hide_index=True, use_container_width=True)
    with t_plan:
        if not b["plans"]:
            st.caption("No plan recorded.")
        for p in b["plans"]:
            st.markdown(f"**{p['direction']}** plan · {p['status']} · entry {num(p.get('planned_entry'), 5)}, "
                        f"stop {num(p.get('planned_stop'), 5)}, target {num(p.get('planned_target'), 5)}")
            st.caption("Planned prices are never copied into actual fills. " +
                       ", ".join(f"{k}: {prov(v)}" for k, v in (p.get("provenance") or {}).items()))
    with t_trades:
        if not b["trades"]:
            st.caption("No executed trades. A chart or position drawing is not an execution.")
        for t in b["trades"]:
            _trade(j, t, b["events"].get(t["id"], []))
    with t_review:
        for r in b["reviews"]:
            st.markdown(f"**Outcome review {r['created_at']}** · direction {r['directional_result']} · "
                        f"setup {r['setup_identification']} · hypothetical {r['hypothetical_outcome']}")
            st.dataframe(frame(r["scenario_results"]), hide_index=True, use_container_width=True)
        for e in b["behaviour"]:
            st.markdown(f"- **{e['category'].replace('_', ' ')}** ({e['status'].replace('_', ' ')}): {e.get('user_statement') or e.get('ai_interpretation')}")
        if not b["reviews"] and not b["behaviour"]:
            st.caption("No outcome review or behaviour notes yet.")
    with t_quality:
        st.markdown("**Missing (required)**")
        st.dataframe(frame(a.get("missing_required"), ["field", "priority", "question", "reason"]), hide_index=True, use_container_width=True)
        st.markdown("**Missing (optional)**")
        st.dataframe(frame(a.get("missing_optional"), ["field", "priority", "question", "reason"]), hide_index=True, use_container_width=True)
        st.markdown("**Derived by the journal**")
        st.json(a.get("derived") or [])
        st.markdown("**Verified statistics eligibility**")
        st.json(a.get("verified_statistics") or {})
