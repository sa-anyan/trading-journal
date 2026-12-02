import streamlit as st

from src.auth import current_user_email, logout, require_auth, _secret, _allowed_emails
from src.db import init_db
from src.database import using_cloud_database
from src.ui import apply_premium_theme, hero
from views.dashboard import render as render_dashboard
from views.home import render as render_home
from views.import_paper import render as render_paper
from views.import_replay import render as render_replay
from views.journal import render as render_journal
from views.lab import render as render_lab
from views.strategy import render as render_strategy
from views.intelligence import render as render_intelligence, SECTIONS
from views.import_workbook import render as render_workbook

st.set_page_config(
    page_title="T-Journal · Trading Intelligence",
    page_icon="◈",
    layout="wide",
    initial_sidebar_state="expanded",
)

apply_premium_theme()

if not require_auth():
    st.stop()

init_db()

hero(
    "T-Journal",
    "Your trading intelligence workspace. Discuss in ChatGPT; preserve the evidence and decisions here.",
    "Conversation • Evidence • Quantitative Research",
)

NAVIGATION={name:(lambda name=name:render_intelligence(name)) for name in SECTIONS if name!="Imports and Exports"}
LEGACY={"Historical dashboard":render_dashboard,"Historical journal":render_journal,"Historical strategy builder":render_strategy,"Historical strategy lab":render_lab,"Import Replay":render_replay,"Import Paper Log":render_paper,"Import CSV / Excel":render_workbook}
def imports_and_exports():
    st.header("Imports and Exports")
    st.caption("Historical and recovery workflows. Imported records remain distinct from chat-created executions.")
    configured=_secret("LEGACY_OWNER_EMAIL") or _secret("OWNER_EMAIL")
    allowed=_allowed_emails()
    legacy_owner=str(configured).strip().lower() if configured else next(iter(allowed)) if len(allowed)==1 else None
    if current_user_email()!=legacy_owner:
        st.info("Historical tables have no per-user ownership. Their owner must configure LEGACY_OWNER_EMAIL before they can be accessed here.")
        return
    task=st.selectbox("Historical tools",list(LEGACY))
    LEGACY[task]()
NAVIGATION["Imports and Exports"]=imports_and_exports

choice=st.sidebar.radio("Navigate",list(NAVIGATION.keys()))
st.sidebar.divider()
st.sidebar.subheader("ChatGPT journal tools")
st.sidebar.link_button(
    "Connect journal account",
    "https://trading-journal-tools.saanyan002.chatgpt.site",
    use_container_width=True,
)
st.sidebar.link_button(
    "Open ChatGPT plugin",
    "https://chatgpt.com/plugins/plugin_asdk_app_sites_75e2974033a481918d18c564d029a84c",
    use_container_width=True,
)
st.sidebar.caption(
    "Link your journal on the connection page, then enable Trading Journal Tools "
    "in ChatGPT to save chart notes and screenshots."
)
st.sidebar.divider()
st.sidebar.caption("Signed in · " + str(current_user_email()))
if using_cloud_database():
    st.sidebar.caption("Database · PostgreSQL cloud")
else:
    st.sidebar.caption("Database · SQLite local")
if st.sidebar.button("Sign out",use_container_width=True):
    logout()
NAVIGATION[choice]()
