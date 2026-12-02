import hashlib
import streamlit as st
from src.workbook_import import read_workbook,map_workbook,FIELDS
from views.import_helpers import choose_version,save_form

def render():
    st.header("Historical workbook import")
    st.caption("Migration and reconciliation fallback. Records stay in the historical archive and are not silently combined with chat-created executions.")
    version_id,chosen=choose_version("workbook_version")
    uploaded=st.file_uploader("CSV or XLSX",type=["csv","xlsx"],key="workbook")
    if not uploaded:return
    try:
        data=uploaded.getvalue();frame=read_workbook(data,uploaded.name)
        st.dataframe(frame.head(30),hide_index=True,use_container_width=True)
        mapping={}
        with st.expander("Column mapping",expanded=True):
            for field in FIELDS:
                options=[None]+list(frame.columns)
                initial=options.index(field) if field in options else 0
                mapping[field]=st.selectbox(field.replace("_"," ").title(),options,index=initial,format_func=lambda v:"Unknown / not mapped" if v is None else str(v),key="map-"+field)
        timezone=st.text_input("Timezone for naive source timestamps",placeholder="Europe/London")
        if not timezone:
            st.info("Specify the source timezone before validating timestamps. No timezone is guessed.")
            return
        trades,errors=map_workbook(frame,mapping,hashlib.sha256(data).hexdigest(),timezone)
        if errors:
            st.warning(f"{len(errors)} row(s) need correction. Valid rows are previewed separately.")
            st.dataframe(errors,hide_index=True)
        if trades.empty:return
        st.dataframe(trades.drop(columns=["trade_notes"]),hide_index=True,use_container_width=True)
        if trades["symbol"].nunique()!=1:
            st.info("Split the workbook by instrument before assigning session classification.")
            return
        st.caption("Exact-file row fingerprints prevent replaying this import. Edited files are not automatically reconciled to broker orders; review duplicate candidates before saving. Original row values, mapping and source checksum are retained in trade notes.")
        save_form(trades,str(trades.iloc[0]["symbol"]),"Historical workbook",uploaded.name,"workbook",version_id,chosen)
    except (ValueError,KeyError,TypeError,FileNotFoundError) as error:
        st.error(str(error))
