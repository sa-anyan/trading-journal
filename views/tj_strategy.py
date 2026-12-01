"""Strategy Intelligence: versions, rules and performance by strategy dimension."""

import streamlit as st

from src.ui import section_label
from views.tj_common import frame, guarded, journal, money, num

DIMENSIONS = ["strategy_version", "setup_class", "trendline_timeframe", "execution_timeframe", "session", "symbol",
              "direction", "stop_method", "atr_buffer", "target_r_planned", "adherence", "weekday", "month", "account"]


def render():
    section_label("Strategy Intelligence")
    st.header("Strategies")
    j = journal()
    with guarded("load strategies"):
        versions = j.strategies()
    if not versions:
        st.info("No strategies yet. Describe your strategy in ChatGPT and it will draft, clarify and lock a version here.")
        return
    families = {}
    for v in versions:
        families.setdefault(v.get("name"), []).append(v)
    name = st.selectbox("Strategy", sorted(families))
    with guarded("load the strategy"):
        bundle = j.strategy(name=name)
    vs = sorted(families[name], key=lambda v: v["created_at"])
    labels = {v["id"]: f"{v['version']} · {v.get('status', 'locked')}" for v in vs}
    vid = st.selectbox("Version", list(labels), index=len(vs) - 1, format_func=labels.get)
    v = next(x for x in vs if x["id"] == vid)

    t_rules, t_perf, t_cmp = st.tabs(["Rules", "Performance", "Compare versions"])
    with t_rules:
        if v.get("original_explanation"):
            st.markdown("**In your words**")
            st.markdown(f"> {v['original_explanation']}")
        rules = (v.get("rules") or {}).get("rules") or []
        if rules:
            st.dataframe(frame(rules, ["id", "category", "text", "required", "kind", "definition_status"]), hide_index=True, use_container_width=True)
            ambiguous = [r["id"] for r in rules if r.get("definition_status") == "ambiguous"]
            if ambiguous:
                st.warning("Still ambiguous: " + ", ".join(ambiguous) + ". Define them in ChatGPT before relying on adherence statistics.")
        else:
            st.json(v.get("rules") or {})
        if v.get("clarifications"):
            with st.expander("Clarifications"):
                st.json(v["clarifications"])
        if bundle.get("found") is False:
            st.caption("Strategy family not found through the tool; showing stored version only.")
    with t_perf:
        c1, c2 = st.columns([2, 1])
        dims = c1.multiselect("Group by", DIMENSIONS, default=["setup_class"])
        verified = c2.toggle("Verified trades only", value=True)
        with guarded("calculate performance"):
            perf = j.performance(strategy_version_id=vid, group_by=dims, verified_only=verified)
        groups = perf.get("groups") or []
        if not groups:
            st.caption("No closed trades match.")
        rows = [{**{k: (g.get("group") or {}).get(k) for k in dims}, "currency": g["currency"], "trades": g["trades"],
                 "win rate": num(g["win_rate"] * 100, 1, "%"),
                 "95% CI": f"{num(g['win_rate_ci95']['low'] * 100, 0)}–{num(g['win_rate_ci95']['high'] * 100, 0)}%",
                 "expectancy": money(g["expectancy_per_trade"], g["currency"]), "avg R": num(g.get("average_r")),
                 "profit factor": num(g.get("profit_factor")) if g.get("profit_factor") is not None else "undefined",
                 "net": money(g["net_pnl"], g["currency"]), "sample": g.get("sample_warning") or ""} for g in groups]
        st.dataframe(frame(rows), hide_index=True, use_container_width=True)
        st.caption(" · ".join(f"{k}: {d}" for k, d in (perf.get("definitions") or {}).items()))
    with t_cmp:
        if len(vs) < 2:
            st.caption("Only one version.")
        else:
            a = st.selectbox("From", list(labels), format_func=labels.get, key="cmp_a")
            b = st.selectbox("To", list(labels), index=len(vs) - 1, format_func=labels.get, key="cmp_b")
            if a != b:
                with guarded("compare versions"):
                    st.json(j.compare_versions(a, b))
