import streamlit as st

from src.auth import current_user_email, logout, require_auth
from src.db import init_db
from src.database import using_cloud_database
from src.ui import apply_premium_theme, hero
from views.dashboard import render as render_dashboard
from views.home import render as render_home
from views.journal import render as render_journal
from views.lab import render as render_lab
from views.strategy import render as render_strategy
from views import (tj_accounts, tj_command, tj_imports, tj_journal, tj_lessons, tj_observations,
                   tj_psychology, tj_quality, tj_research, tj_strategy)

st.set_page_config(
    page_title="T-Journal",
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
    "ChatGPT reads your charts and your words. T-Journal stores, validates and calculates.",
    "Journal • Strategy Intelligence • Research",
)

NAVIGATION={
    "⌂  Command Centre":tj_command.render,
    "◎  Observations":tj_observations.render,
    "≡  Trade Journal":tj_journal.render,
    "◇  Strategy Intelligence":tj_strategy.render,
    "⌁  Research Lab":tj_research.render,
    "☯  Psychology":tj_psychology.render,
    "▣  Account Intelligence":tj_accounts.render,
    "✎  Lessons":tj_lessons.render,
    "✓  Data Quality":tj_quality.render,
    "↓  Imports":tj_imports.render,
}
# The original replay/paper research app stays available unchanged.
LEGACY={
    "Home (legacy)":render_home,
    "Dashboard (legacy)":render_dashboard,
    "Strategy Builder (legacy)":render_strategy,
    "Journal (legacy)":render_journal,
    "Strategy Lab (legacy)":render_lab,
}

section=st.sidebar.radio("Workspace",["T-Journal","Legacy replay lab"],horizontal=True)
pages=NAVIGATION if section=="T-Journal" else LEGACY
choice=st.sidebar.radio("Navigate",list(pages.keys()))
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
pages[choice]()
