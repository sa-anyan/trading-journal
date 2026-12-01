"""Lessons and playbook."""

import streamlit as st

from src.tj.backend import new_request_id
from src.ui import section_label
from views.tj_common import frame, guarded, journal


def render():
    section_label("Lessons")
    st.header("Lessons and playbook")
    j = journal()
    with guarded("load lessons"):
        lessons = j.lessons()
        playbook = j.playbook()
    status = st.multiselect("Status", ["proposed", "testing", "validated", "rejected"], default=["proposed", "testing", "validated"])
    shown = [l for l in lessons if l["validation_status"] in status]
    for l in shown:
        with st.container(border=True):
            st.markdown(f"**{l['description']}**")
            st.caption(f"{l['validation_status']} · confidence {l['confidence']} · from {len(l.get('source_entry_ids') or [])} case(s)")
            if l.get("evidence"):
                st.markdown(l["evidence"])
            if l.get("proposed_rule"):
                st.markdown(f"Proposed rule: _{l['proposed_rule']}_")
    if not shown:
        st.caption("No lessons with that status.")

    with st.expander("Add a lesson"):
        with st.form("lesson"):
            d = st.text_area("Lesson")
            ev = st.text_area("Evidence (which trades or reviews show this)")
            conf = st.selectbox("Confidence", ["low", "medium", "high"])
            rule = st.text_input("Proposed rule (optional)")
            if st.form_submit_button("Save lesson") and d.strip():
                key = st.session_state.setdefault("rk_lesson", new_request_id())
                with guarded("save the lesson"):
                    r = j.tool("create_lesson", {"description": d, "evidence": ev, "confidence": conf, "proposed_rule": rule}, key)
                st.session_state.pop("rk_lesson", None)
                st.success(f"Lesson {r['record_id'][:8]} stored.")
                st.rerun()

    section_label("Playbook")
    for k, v in playbook.items():
        if isinstance(v, list) and v:
            st.markdown(f"**{k.replace('_', ' ').capitalize()}**")
            st.dataframe(frame(v), hide_index=True, use_container_width=True)
