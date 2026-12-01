"""Research Lab: experiments, R/ATR ladders, excursions and resampling."""

import pandas as pd
import plotly.express as px
import streamlit as st

from src.tj import stats
from src.tj.backend import new_request_id
from src.ui import polish_figure, section_label
from views.tj_common import frame, guarded, journal, num, pct


def _realised_r(trades, verified_only=True):
    out = []
    for t in trades:
        calc = t.get("calculations") or {}
        if verified_only and not calc.get("verified_stats_eligible"):
            continue
        r = (calc.get("metrics") or {}).get("realised_r")
        if r is not None:
            out.append(float(r))
    return out


def _experiments(j):
    with guarded("load experiments"):
        exps = j.experiments()
    if exps:
        labels = {e["id"]: f"{e['title']} · {e['method'].replace('_', ' ')} · {e['status']}" for e in exps}
        eid = st.selectbox("Experiment", list(labels), format_func=labels.get)
        e = next(x for x in exps if x["id"] == eid)
        st.markdown(f"**Hypothesis:** {e['hypothesis']}")
        if e.get("user_statement"):
            st.markdown(f"> {e['user_statement']}")
        if st.button("Run experiment", type="primary"):
            with guarded("run the experiment"):
                e = j.run_experiment(eid)["data"]
            st.success("Experiment run and stored.")
        res = e.get("results")
        if res:
            if res.get("result_kind") == "hypothetical":
                st.warning(res.get("label"))
            if res.get("sample_warning"):
                st.warning(res["sample_warning"])
            variants = res.get("variants") or []
            if variants and "summary" in variants[0]:
                st.dataframe(frame([{"variant": v["variant"], **(v.get("summary") or {})} for v in variants]), hide_index=True, use_container_width=True)
            elif variants:
                st.dataframe(frame(variants), hide_index=True, use_container_width=True)
            with st.expander("Assumptions and raw results"):
                st.json(res)
    else:
        st.caption("No experiments yet.")

    with st.expander("New experiment"):
        method = st.selectbox("Method", ["hypothetical_expectancy", "target_ladder", "stop_buffer_ladder"],
                              format_func=lambda m: m.replace("_", " "))
        with st.form("new_experiment"):
            title = st.text_input("Title")
            hypothesis = st.text_area("Hypothesis")
            args = {"title": title, "hypothesis": hypothesis, "method": method}
            if method == "hypothetical_expectancy":
                st.caption("Assumed inputs. The result is labelled hypothetical and never mixed with measured results.")
                raw = st.text_area("Variants (win rate, reward R per line)", "0.45, 2\n0.35, 3")
                variants = []
                for line in raw.splitlines():
                    if "," in line:
                        p, r = (float(x) for x in line.split(",")[:2])
                        variants.append({"win_rate": p, "reward_r": r})
                args["assumptions"] = {"variants": variants}
            else:
                provider = st.text_input("Candle provider", "tradingview_export")
                tf = st.selectbox("Candle timeframe", ["1m", "3m", "5m", "15m", "1h"])
                if method == "target_ladder":
                    ladder = st.multiselect("Target R values", [1, 1.5, 2, 2.5, 3, 4, 5], default=[1, 2, 3, 4, 5])
                    args["variables"] = {"provider": provider, "timeframe": tf, "targets_r": ladder}
                else:
                    ladder = st.multiselect("ATR buffers", [0, 0.25, 0.5, 0.75, 1, 1.5], default=[0, 0.25, 0.5, 0.75, 1, 1.5])
                    atr_tf = st.selectbox("ATR timeframe", ["15m", "5m", "1h"])
                    target = st.number_input("Target R", value=2.0, min_value=0.5)
                    args["variables"] = {"provider": provider, "timeframe": tf, "atr_timeframe": atr_tf, "atr_period": 14, "target_r": target,
                                         "atr_buffers": ladder}
            if st.form_submit_button("Create"):
                key = st.session_state.setdefault("rk_new_experiment", new_request_id())
                with guarded("create the experiment"):
                    r = j.tool("create_experiment", args, key)
                st.session_state.pop("rk_new_experiment", None)
                st.success(f"Experiment {r['record_id'][:8]} created.")
                st.rerun()


def _resampling(j):
    verified = st.toggle("Verified trades only", value=True, key="rs_verified")
    with guarded("load closed trades"):
        trades = j.closed_trades()
    rs = _realised_r(trades, verified)
    st.caption(f"{len(rs)} closed trades with realised R. {stats.CAVEAT}")
    if len(rs) < 5:
        st.info("At least five closed trades with known initial risk and net P&L are needed.")
        return
    ci = stats.bootstrap_mean_ci(rs)
    c = st.columns(3)
    c[0].metric("Expectancy (R)", num(ci["mean"], 3))
    c[1].metric("95% bootstrap interval", f"{num(ci['low'], 2)} to {num(ci['high'], 2)}")
    c[2].metric("P(expectancy > 0)", pct(ci["probability_mean_above_zero"]))
    horizon = st.slider("Next N trades", 20, 500, 100, step=10)
    mc = stats.monte_carlo(rs, horizon=horizon)
    st.dataframe(pd.DataFrame({"total R": mc["total_r_percentiles"], "max drawdown (R)": mc["max_drawdown_r_percentiles"]}).T,
                 use_container_width=True)
    st.caption(f"P(total < 0) = {pct(mc['probability_total_negative'])} · 95th percentile losing streak {mc['losing_streak_p95']} trades")
    section_label("Risk of ruin (e.g. a prop-firm max loss)")
    a, b = st.columns(2)
    risk = a.number_input("Risk per trade (% of balance)", 0.1, 10.0, 1.0, 0.1) / 100
    limit = b.number_input("Max loss limit (% of starting balance)", 1.0, 50.0, 10.0, 0.5) / 100
    rr = stats.risk_of_ruin(rs, risk, limit, horizon=horizon)
    st.metric("Probability of hitting the limit", pct(rr["probability_of_ruin"]))
    st.caption(rr["caveat"])


def _excursions(j):
    c1, c2 = st.columns(2)
    provider = c1.text_input("Candle provider", "tradingview_export", key="mae_provider")
    tf = c2.selectbox("Candle timeframe", ["1m", "3m", "5m", "15m"], key="mae_tf")
    if not st.button("Analyse MAE / MFE"):
        return
    with guarded("analyse excursions"):
        r = j.excursions(provider=provider, timeframe=tf)
    st.caption(r["method"])
    df = pd.DataFrame(r["trades"])
    if df.empty:
        st.info("No trades with full candle coverage. Import candles on the Imports page.")
    else:
        fig = px.scatter(df, x="mae_r", y="mfe_r", color="result", hover_data=["symbol", "setup_class", "realised_r"])
        st.plotly_chart(polish_figure(fig, "MAE vs MFE (in R)"), use_container_width=True)
        st.dataframe(df, hide_index=True, use_container_width=True)
    if r["skipped"]:
        with st.expander(f"{len(r['skipped'])} trades skipped"):
            st.dataframe(frame(r["skipped"]), hide_index=True)


def render():
    section_label("Research Lab")
    st.header("Research")
    j = journal()
    t1, t2, t3 = st.tabs(["Experiments", "Resampling", "MAE / MFE"])
    with t1:
        _experiments(j)
    with t2:
        _resampling(j)
    with t3:
        _excursions(j)
