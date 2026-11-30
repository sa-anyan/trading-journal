import streamlit as st
from src.auth import current_user_email
from src.chat_journal import init_chat_db,list_events,list_assets,KINDS,attach_asset

def render():
    st.header("Trading Intelligence · Chat Journal")
    init_chat_db()
    owner=current_user_email()
    rows=list_events(owner,500)
    if not rows:
        st.info("No chat events yet. Connect the private ingestion service to populate this journal.")
        return
    cols=st.columns(4)
    for col,label,value in zip(cols,["Observations","Executions","Closed events","Research"],[sum(r["kind"]=="observation" for r in rows),sum(r["kind"]=="execution" for r in rows),sum(r["kind"]=="close" for r in rows),sum(r["kind"]=="experiment" for r in rows)]):
        col.metric(label,value)
    symbol=st.selectbox("Instrument",["All"]+sorted({r["symbol"] for r in rows}))
    kinds=st.multiselect("Event types",sorted(KINDS),default=sorted(KINDS))
    for r in rows:
        if (symbol!="All" and r["symbol"]!=symbol) or r["kind"] not in kinds:
            continue
        with st.expander(f'{r["symbol"]} · {r["kind"].replace("_"," ").title()} · {r["observed_at"] or r["created_at"]}'):
            st.caption(f'Case {r["case_id"]} · Event {r["id"]}')
            p=r["payload"]
            if p.get("analysis"): st.write(p["analysis"])
            if p.get("user_text"): st.write("User note: "+str(p["user_text"]))
            st.json(p,expanded=False)
            for a in list_assets(owner,r["id"]):
                st.image(a["data"],caption=a["role"].title(),use_container_width=True)
                st.download_button("Original bytes · "+a["role"],a["data"],file_name=a["id"]+"."+a["mime"].split("/")[-1],mime=a["mime"],key=a["id"])
            with st.form("attach-"+r["id"]):
                image=st.file_uploader("Attach missing image",type=["png","jpg","jpeg","webp"],key="upload-"+r["id"])
                role=st.radio("Image type",["original","generated"],key="role-"+r["id"],horizontal=True)
                if st.form_submit_button("Save attachment") and image:
                    attach_asset(owner,r["id"],role,image.type,image.getvalue())
                    st.rerun()
