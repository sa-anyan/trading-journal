"""Shared helpers for the T-Journal views."""

from __future__ import annotations

import os
from contextlib import contextmanager

import pandas as pd
import streamlit as st

from src.tj.backend import JournalError, PgBackend, SupabaseBackend
from src.tj.repo import Journal

PROVENANCE_BADGES = {
    "user_confirmed": "✓ confirmed", "broker_imported": "✓ broker", "calculated": "∑ calculated",
    "screenshot_visible": "◳ screenshot", "user_reported": "≈ reported", "estimated": "~ estimated",
    "strategy_default": "◇ default", "ai_inferred": "? AI inferred", "unknown": "· unknown",
}
STATE_LABELS = {
    "observation": "Observation", "setup_identified": "Setup identified", "planned": "Planned",
    "pending_execution": "Pending execution", "open": "Open", "managed": "Managed", "partially_closed": "Partially closed",
    "closed": "Closed", "reviewed": "Reviewed", "missed": "Missed", "invalidated": "Invalidated", "archived": "Archived",
}


def journal() -> Journal:
    """The signed-in user's journal. Never uses the service role."""
    uid = st.session_state.get("auth_user_id")
    dsn = os.getenv("TJ_PG_DSN")
    if dsn and uid:  # local development against a plain PostgreSQL
        return Journal(PgBackend(dsn, uid))
    token = st.session_state.get("auth_access_token")
    if not token:
        st.error("Sign in to load your journal.")
        st.stop()
    key = ("tj_backend", token)
    if st.session_state.get("tj_backend_key") != key:
        from src.auth import auth_client

        st.session_state["tj_backend"] = SupabaseBackend(auth_client(), token, st.session_state.get("auth_refresh_token"))
        st.session_state["tj_backend_key"] = key
    return Journal(st.session_state["tj_backend"])


def _refresh_session() -> bool:
    try:
        from src.auth import auth_client

        res = auth_client().auth.refresh_session(st.session_state.get("auth_refresh_token"))
        st.session_state["auth_access_token"] = res.session.access_token
        st.session_state["auth_refresh_token"] = res.session.refresh_token
        return True
    except Exception:
        return False


@contextmanager
def guarded(what: str = "load this view"):
    """Show journal errors plainly instead of a stack trace."""
    try:
        yield
    except JournalError as e:
        if e.code == "SESSION_EXPIRED" and _refresh_session():
            st.rerun()
        st.error(f"Could not {what}: {e.message} ({e.code})")
        if e.details:
            with st.expander("Details"):
                st.json(e.details)
        st.stop()


def money(v, ccy=None):
    if v is None or (isinstance(v, float) and pd.isna(v)):
        return "—"
    s = f"{float(v):,.2f}"
    return f"{s} {ccy}" if ccy else s


def num(v, digits=2, suffix=""):
    if v is None or (isinstance(v, float) and pd.isna(v)):
        return "—"
    return f"{float(v):,.{digits}f}{suffix}"


def pct(v):
    return "—" if v is None else f"{float(v) * 100:.1f}%"


def prov(p):
    return PROVENANCE_BADGES.get(p or "unknown", p)


def frame(rows, columns=None):
    df = pd.DataFrame(rows or [])
    if columns and not df.empty:
        df = df[[c for c in columns if c in df.columns]]
    return df


def short(uuid_text):
    return str(uuid_text)[:8] if uuid_text else "—"


def sample_note(n):
    if n is None:
        return ""
    if n < 30:
        return f"Only {n} trades: anecdotal, not evidence of an edge."
    if n < 100:
        return f"{n} trades: estimates are still uncertain."
    return f"{n} trades."
