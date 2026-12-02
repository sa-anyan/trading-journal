import streamlit as st
from src.paper_parser import parse_paper_activity_log
from src.ui import section_label
from views.import_helpers import choose_version, save_form

def render():
    section_label("Data ingestion")
    st.header("Import Paper Trading Activity Log")
    version_id,chosen=choose_version("paper_version")
    uploaded=st.file_uploader("Upload Paper Trading Activity Log",type=["csv"],key="paper_upload")
    if uploaded is None:
        return
    try:
        trades=parse_paper_activity_log(uploaded,uploaded.name)
        if trades.empty:
            st.warning("No complete market entry/exit pairs were found. Stop/limit executions without matching order intents cannot be reconstructed from this log.")
            return
        st.warning("Paper log price × units values are estimates. They do not establish account-currency P&L, contract multiplier, financing or fees. These records are not verified actual executions.")
        st.dataframe(trades[["symbol","direction","entry_time","exit_time","entry_price","exit_price","quantity","net_pnl","pnl_source"]],hide_index=True,use_container_width=True)
        symbols=trades["symbol"].dropna().unique()
        if len(symbols)!=1:
            st.warning("This log contains multiple instruments. Split it by instrument before assigning session classification.")
            return
        save_form(trades,str(symbols[0]),"Paper Trading",uploaded.name,"paper",version_id,chosen)
    except (ValueError,KeyError,TypeError) as error:
        st.error(str(error))
