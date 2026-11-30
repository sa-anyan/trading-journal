import streamlit as st

from src.auth import current_user_email, logout, require_auth
from src.db import init_db
from src.database import using_cloud_database
from src.ui import apply_premium_theme, hero
from views.chat_journal import render as render_chat_journal
from views.dashboard import render as render_dashboard
from views.home import render as render_home
from views.import_paper import render as render_paper
from views.import_replay import render as render_replay
from views.journal import render as render_journal
from views.lab import render as render_lab
from views.strategy import render as render_strategy

st.set_page_config(
    page_title="Trading Journal",
    page_icon="◈",
    layout="wide",
    initial_sidebar_state="expanded",
)

apply_premium_theme()

if not require_auth():
    st.stop()

init_db()

hero(
    "Trading Journal",
    "A strategy research lab for discovering where your edge works — and where it does not.",
    "Replay • Paper Trading • Strategy Intelligence",
)

NAVIGATION={
    "⌂  Home":render_home,
    "◈  Dashboard":render_dashboard,
    "◇  Strategy Builder":render_strategy,
    "↓  Import Replay":render_replay,
    "↓  Import Paper Log":render_paper,
    "≡  Journal":render_journal,
    "◈  Chat Journal":render_chat_journal,
    "⌁  Strategy Lab":render_lab,
}

choice=st.sidebar.radio("Navigate",list(NAVIGATION.keys()))
st.sidebar.divider()
st.sidebar.caption("Signed in · " + str(current_user_email()))
if using_cloud_database():
    st.sidebar.caption("Database · PostgreSQL cloud")
else:
    st.sidebar.caption("Database · SQLite local")
if st.sidebar.button("Sign out",use_container_width=True):
    logout()
NAVIGATION[choice]()
