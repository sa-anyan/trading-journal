"""Account Intelligence: balances, snapshots and prop-firm rule progress."""

import pandas as pd
import plotly.express as px
import streamlit as st

from src.ui import polish_figure, section_label
from views.tj_common import frame, guarded, journal, money


def render():
    section_label("Account Intelligence")
    st.header("Accounts")
    j = journal()
    with guarded("load accounts"):
        accounts = j.accounts()
    if not accounts:
        st.info("No accounts yet. Ask ChatGPT to create one (for example, an FTMO challenge) or share an account dashboard screenshot.")
        return
    labels = {a["id"]: f"{a['name']} · {a['account_type'].replace('_', ' ')} · {a['currency']}" for a in accounts}
    aid = st.selectbox("Account", list(labels), format_func=labels.get)
    with guarded("load the account"):
        status = j.account_status(aid)
        snaps = j.snapshots(aid)
    acc = status["account"]
    ccy = acc["currency"]
    jt = status.get("journal_trades") or {}

    c = st.columns(4)
    latest = snaps[0] if snaps else None
    c[0].metric("Starting capital", money(acc.get("initial_capital"), ccy))
    c[1].metric("Latest balance (platform)", money(latest.get("balance") if latest else None, ccy),
                help=f"From a snapshot captured {latest['captured_at']}" if latest else "No snapshot yet")
    c[2].metric("Latest equity (platform)", money(latest.get("equity") if latest else None, ccy))
    c[3].metric("Verified journal P&L", money(jt.get("verified_net_pnl"), ccy),
                help=f"{jt.get('verified_closed', 0)} verified closed trades in this journal")

    pp = status.get("prop_progress")
    if isinstance(pp, list) and pp:
        section_label("Prop-firm rules")
        rows = [{"rule": r["rule"].replace("_", " "), "limit": r.get("limit"), "remaining": r.get("remaining"),
                 "status": (r.get("status") or "").replace("_", " "), "basis": r.get("basis")} for r in pp]
        st.dataframe(frame(rows), hide_index=True, use_container_width=True)
        st.caption("Statuses are internal estimates from your snapshots and journalled trades. Your platform is the authority; "
                   "the journal never marks an objective as passed.")
    elif isinstance(pp, dict) and pp.get("configured") is False and acc["account_type"].startswith("prop"):
        st.caption("No prop-firm rule set linked. Ask ChatGPT to record the firm's rules (it will ask you to confirm each one).")
    st.caption(status.get("note", ""))

    if snaps:
        section_label("Snapshots (exact values read from your platform)")
        df = pd.DataFrame(snaps)
        df["time"] = df["observed_at"].fillna(df["captured_at"])
        plot = df.melt(id_vars="time", value_vars=[c for c in ("balance", "equity") if c in df], var_name="series").dropna()
        if not plot.empty:
            st.plotly_chart(polish_figure(px.line(plot.sort_values("time"), x="time", y="value", color="series", markers=True),
                                          f"Balance and equity ({ccy})"), use_container_width=True)
        st.dataframe(frame(snaps, ["observed_at", "captured_at", "balance", "equity", "unrealised_pnl", "realised_pnl", "notes"]),
                     hide_index=True, use_container_width=True)
