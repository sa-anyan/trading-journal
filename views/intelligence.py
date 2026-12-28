"""Owner-scoped intelligence UI; calculations and mutations belong to the gateway."""
import html
import json
import math
from decimal import Decimal
import pandas as pd
import plotly.graph_objects as go
import streamlit as st
from src.journal_client import JournalClient, JournalUnavailable, SITE
from src.ui import section_label

SECTIONS=["Command Centre","ChatGPT Journal","Market Observations","Active Opportunities","Trade Journal","Open Positions","Strategy Intelligence","Research Lab","Visual Evidence","Trading Psychology","Account Intelligence","Lessons and Playbook","Mentorship Centre","Data Quality","Settings","Imports and Exports"]

def schematic_figure(spec):
    if spec.get("basis") not in {"conceptual","schematic","approximate","calibrated"}:
        raise ValueError("Unverified OHLC must not be rendered as real candles")
    def points(items):
        if not isinstance(items,list) or not 2 <= len(items) <= 1000:
            raise ValueError("Invalid schematic path")
        for p in items:
            if not isinstance(p,list) or len(p)!=2 or not all(isinstance(v,(int,float)) and not isinstance(v,bool) and math.isfinite(v) and 0<=v<=1 for v in p):
                raise ValueError("Invalid normalised geometry")
        return [p[0] for p in items],[p[1] for p in items]
    x,y=points(spec["price_path"])
    fig=go.Figure(go.Scatter(x=x,y=y,mode="lines",name="Approximate price path",line=dict(color="#2fd094",width=3)))
    colours={"1D":"#d7b768","D":"#d7b768","4H":"#a78bfa","1H":"#61a7ff","15M":"#22d3ee","3M":"#fb923c","unknown":"#94a3b8"}
    for line in spec.get("trendlines",[])[:100]:
        x,y=points(line["points"]);tf=str(line.get("timeframe","unknown"))
        fig.add_scatter(x=x,y=y,mode="lines",name=html.escape(tf+" · "+str(line.get("label",""))),line=dict(color=colours.get(tf.upper(),"#94a3b8"),dash="dash",width=2))
    for marker in spec.get("markers",[])[:100]:
        point=marker.get("point",[])
        if len(point)==2 and all(isinstance(v,(int,float)) and math.isfinite(v) and 0<=v<=1 for v in point):
            fig.add_scatter(x=[point[0]],y=[point[1]],mode="markers+text",text=[html.escape(str(marker.get("label","")))],name=str(marker.get("type","event")))
    for zone in spec.get("zones",[])[:100]:
        x,y=points(zone["corners"])
        fig.add_shape(type="rect",x0=min(x),x1=max(x),y0=min(y),y1=max(y),fillcolor="rgba(97,167,255,.12)",line_color="#61a7ff")
    fig.update_layout(title="AI schematic · not verified historical OHLC",template="plotly_dark",paper_bgcolor="#071422",plot_bgcolor="#0d1e30",height=450,
        xaxis_title="Normalised chart position",yaxis_title="Normalised price position",legend=dict(orientation="h"))
    return fig

def _positions(cases):
    return [{**p,"case_id":c["id"],"title":c["title"],"symbol":p.get("symbol") or c.get("symbol"),"strategy_id":p.get("strategy_version_id") if "strategy_version_id" in p else c.get("strategy_id")} for c in cases for p in c.get("case_state",{}).get("positions",[])]

def _display_positions(positions):
    if not positions:
        st.info("No executed positions in this sample. Chart observations remain separate from trades.")
        return
    rows=[]
    for p in positions:
        m=p.get("metrics",{})
        rows.append({"Instrument":p.get("symbol"),"Direction":p.get("direction","Unknown"),"Status":p.get("status"),"Mode":p.get("mode"),"Open quantity":m.get("open_quantity"),"Net P&L":m.get("net_realised_pnl"),"Currency":m.get("currency"),"Realised R":m.get("realised_r"),"Reported R":m.get("user_reported_r"),"Verified performance":m.get("verified_performance_eligible",False)})
    st.dataframe(pd.DataFrame(rows),hide_index=True,width="stretch")

def case_detail(client, case):
    st.subheader(case["title"])
    st.caption("Case · "+case["id"]+" · Revision "+str(case["revision"]))
    assets=client.rows("journal_attachments",entry_id="eq."+case["id"],order="created_at,id")
    analyses=client.rows("journal_analyses",entry_id="eq."+case["id"],order="created_at,id")
    events=client.rows("journal_case_events",entry_id="eq."+case["id"],order="resulting_revision,created_at,id")
    attempts=client.rows("journal_attachment_attempts",entry_id="eq."+case["id"],order="created_at.desc,id")
    tabs=st.tabs(["Evidence","Plan and execution","Timeline","Data quality","Lessons"])
    with tabs[0]:
        left,right=st.columns(2)
        originals=[a for a in assets if a.get("asset_role") not in {"schematic","annotation","outcome"}]
        with left:
            st.markdown("**Original evidence**")
            if originals:
                chosen=st.selectbox("Original screenshot",originals,format_func=lambda a:a["filename"],key="asset-"+case["id"])
                st.image(client.image_url(chosen),caption=chosen.get("caption") or chosen["filename"],width="stretch")
                st.caption("SHA-256 · "+str(chosen.get("sha256") or "Not recorded in legacy metadata"))
            else: st.info("No original image is attached. Use the private upload page for this case.")
            st.link_button("Attach original evidence",SITE+"/?entry="+case["id"],width="stretch")
        with right:
            st.markdown("**Structured interpretation**")
            schematics=[a for a in analyses if a.get("observations",{}).get("schematic")]
            if schematics:
                chosen=st.selectbox("Reconstruction",schematics,format_func=lambda a:a["created_at"],key="schematic-"+case["id"])
                try: st.plotly_chart(schematic_figure(chosen["observations"]["schematic"]),width="stretch")
                except (ValueError,KeyError,TypeError): st.warning("This stored schematic needs clarification before it can be rendered.")
            else: st.info("Ask ChatGPT to save a labelled schematic. It will be shown here alongside the original.")
        if case.get("notes"): st.write(case["notes"])
        for a in analyses:
            if a.get("observations",{}).get("schematic"): continue
            with st.expander(a["kind"].replace("_"," ").title()+" · "+a["created_at"]):
                st.write(a["summary"])
                if a.get("uncertainties"): st.warning("; ".join(a["uncertainties"]))
                st.json(a.get("observations",{}),expanded=False)
        outcomes=[a for a in assets if a.get("asset_role")=="outcome"]
        for a in outcomes: st.image(client.image_url(a),caption="Outcome evidence · "+a["filename"],width="stretch")
    with tabs[1]:
        st.markdown("**Original plan**");st.json(case.get("case_state",{}).get("plan"),expanded=True)
        st.markdown("**Actual executions**");_display_positions(_positions([case]))
    with tabs[2]:
        for event in events:
            with st.expander(event["action"].replace("_"," ").title()+" · captured "+event["created_at"]):
                st.caption("Observed · "+str(event.get("observed_at") or "Unknown"))
                st.json(event["payload"],expanded=False)
        if len(events)==100: st.caption("Showing the first 100 events; use the paginated case-events tool for more.")
    with tabs[3]:
        latest={}
        for attempt in attempts:latest.setdefault(attempt["attempt_id"],attempt)
        pending=[a for a in latest.values() if a["status"]!="stored"]
        if pending:st.warning("An image upload is pending or failed. Retry its original file against this same case; do not create an unrelated new case.")
        assessment=case.get("case_state",{}).get("assessment")
        if assessment:
            if case.get("case_state",{}).get("assessment_revision")!=case["revision"]: st.warning("Metadata changed after this assessment. Ask ChatGPT to reassess the case.")
            if assessment.get("suggested_follow_up_question"): st.info(assessment["suggested_follow_up_question"])
            st.json(assessment,expanded=False)
        else: st.info("Ask ChatGPT to assess completeness. Unknown facts will remain unknown until clarified.")
    with tabs[4]:
        for name in ("reviews","lessons","behaviours","mentorship"):
            for item in case.get("case_state",{}).get(name,[]):
                st.markdown("**"+name.replace("_"," ").title()+"**");st.json(item,expanded=False)
    st.download_button("Export current case view (JSON)",json.dumps({"format":"t-journal-case-v1","case":case,"events":events,"analyses":analyses,"assets":assets,"event_limit":100,"events_truncated":len(events)==100},indent=2),file_name="journal-case.json",mime="application/json",key="export-"+case["id"])

def render(section="Command Centre"):
    section_label("T-Journal · Trading intelligence")
    st.header(section)
    st.caption("The user trades. ChatGPT understands. T-Journal remembers, validates, calculates and analyses.")
    st.link_button("Continue in ChatGPT", "https://chatgpt.com/plugins/plugin_asdk_app_sites_75e2974033a481918d18c564d029a84c")
    try:
        client=JournalClient()
        cases=client.rows("journal_entries",order="updated_at.desc,id")
        positions=_positions(cases)
        if len(cases)==100: st.caption("Showing the most recent 100 cases. Use structured search in ChatGPT to retrieve older cases.")
        if section=="ChatGPT Journal":
            st.markdown("### Capture a trade from conversation")
            st.write("Upload your chart to ChatGPT and describe your thinking. Ask it to save a new journal case, not to assume a trade has been executed. At the end, send your outcome screenshot and notes with the same case ID.")
            left,right=st.columns(2)
            with left:
                st.markdown("**Before entry**")
                st.code("Save this drawing and my thoughts as a new journal case. Preserve my words, structure the setup, mark unknowns, and return its case ID.",language=None)
            with right:
                st.markdown("**After the trade**")
                st.code("Update journal case [ID] with this outcome screenshot, actual trade results, management decisions and how I felt. Keep the original plan unchanged.",language=None)
            st.link_button("Open private account connection / image upload",SITE)
            st.caption("Original images require a successful storage receipt; if ChatGPT cannot transfer the bytes, use its private upload link. Plans are not counted as executed trades.")
            if st.button("Refresh journal cases",key="chatgpt-refresh"): st.rerun()
            st.subheader("Conversation journal inbox")
            counts={}
            for case in cases:
                status=case.get("case_state",{}).get("lifecycle","observation")
                counts[status]=counts.get(status,0)+1
            a,b,c=st.columns(3)
            a.metric("Cases in view",len(cases));b.metric("Open / planned",sum(counts.get(k,0) for k in ("watching","planned","pending_execution","executed","managing","partially_closed")));c.metric("Closed / reviewed",sum(counts.get(k,0) for k in ("closed","reviewed")))
            st.caption("Select a case below to see its original drawing, plan, execution timeline, outcome evidence and reflections.")
        elif section=="Command Centre":
            summary=client.request("/rest/v1/rpc/journal_dashboard","POST",{})
            a,b,c,d=st.columns(4)
            a.metric("Journal cases",summary["entries"]);b.metric("Strategies",summary["strategies"]);c.metric("Original images",summary["screenshots"]);d.metric("Open positions in view",sum(p.get("status") in {"executed","managing","partially_closed"} for p in positions))
            for group in summary["confirmed_trade_pnl_by_currency"]: st.metric("Verified net result · "+group["currency"],group["net_pnl"])
            if not summary["confirmed_trade_pnl_by_currency"]: st.info("No eligible realised trade results yet. Observations and plans are not counted as executions.")
            for account in client.rows("journal_accounts",order="created_at.desc",limit="3"):
                snapshots=client.rows("journal_account_snapshots",account_id="eq."+account["id"],order="observed_at.desc.nullslast,captured_at.desc",limit="1")
                if snapshots:
                    snapshot=snapshots[0];st.subheader(account["name"]+" · "+account["currency"])
                    balance,equity=st.columns(2);balance.metric("Latest reported balance",snapshot.get("balance") if snapshot.get("balance") is not None else "Unknown");equity.metric("Latest reported equity",snapshot.get("equity") if snapshot.get("equity") is not None else "Unknown")
                    st.caption("Snapshot observed · "+str(snapshot.get("observed_at") or "Unknown")+" · "+snapshot["source"])
            with st.expander("Strategy and instrument performance"):
                if st.button("Load confirmed performance"):
                    performance=client.call("get_performance_intelligence",{"group_by":["strategy_id","symbol"]})
                    if not performance["groups"]:st.info("No eligible actual results yet. Hypothetical and simulated outcomes remain separate.")
                    for group in performance["groups"]:
                        st.write({k:v for k,v in group.items() if k!="equity_curve"})
                        curve=group.get("equity_curve")
                        if curve:
                            fig=go.Figure(go.Scatter(x=[p["time"] for p in curve],y=[float(p["cumulative_pnl"]) for p in curve],mode="lines+markers",line=dict(color="#d7b768")))
                            fig.update_layout(title="Cumulative realised P&L · "+group["currency"],template="plotly_dark",xaxis_title="Actual exit time",yaxis_title=group["currency"])
                            st.plotly_chart(fig,width="stretch")
                        if group.get("small_sample"):st.warning(group["sample_warning"])
            questions=[c.get("case_state",{}).get("assessment",{}).get("suggested_follow_up_question") for c in cases]
            for q in [q for q in questions if q][:3]: st.info(q)
            st.subheader("Recent research")
        elif section=="Strategy Intelligence":
            strategies=client.rows("journal_strategies",order="name,created_at")
            if not strategies: st.info("Describe your strategy to ChatGPT to create a draft. Lock it when the rules are clear.")
            for strategy in strategies:
                with st.expander(strategy["name"]+" · "+strategy["version"]+" · "+strategy.get("version_status","legacy")):
                    st.write(strategy.get("original_explanation") or strategy.get("description"));st.json(strategy["rules"])
            return
        elif section=="Account Intelligence":
            accounts=client.rows("journal_accounts",order="created_at.desc")
            if not accounts: st.info("Register the account currency and broker through ChatGPT before calculating monetary exposure.")
            for account in accounts:
                st.subheader(account["name"]+" · "+account["currency"])
                snapshots=client.rows("journal_account_snapshots",account_id="eq."+account["id"],order="observed_at.desc.nullslast,captured_at.desc",limit="10")
                if snapshots: st.dataframe(pd.DataFrame([{k:s.get(k) for k in ["observed_at","balance","equity","unrealised_pnl","realised_pnl","source"]} for s in snapshots]),hide_index=True,width="stretch")
                else: st.info("No account snapshot yet. Aggregate account figures never create individual trades.")
                st.json({"rule_version":account.get("rule_version"),"applicable_rules":account.get("rule_definition")},expanded=False)
            return
        elif section=="Research Lab":
            st.caption("Hypothetical assumptions remain separate from measured results. Research can be saved to an existing case through ChatGPT.")
            with st.form("hypothetical-research"):
                reward=st.number_input("Reward (R)",min_value=.01,value=2.0)
                rate=st.number_input("Assumed win rate (%)",min_value=0.0,max_value=100.0,value=70.0)
                if st.form_submit_button("Calculate hypothetical expectancy"):
                    result=client.call("run_research_analysis",{"mode":"hypothetical","scenarios":[{"reward_r":str(reward),"win_rate":str(Decimal(str(rate))/Decimal('100'))}]})
                    st.json(result)
            analyses=client.rows("journal_analyses",kind="eq.strategy_review",order="created_at.desc")
            for a in analyses:
                research=a.get("observations",{}).get("research_result")
                if research:
                    with st.expander(a["summary"]): st.json(research)
            return
        elif section=="Settings":
            st.write("Your journal is scoped to your authenticated account. ChatGPT account linking is managed on the private connection page.")
            st.link_button("Connect journal account",SITE)
            st.caption("No broker-order tools are exposed. Market data requires an authorised provider; none is assumed.")
            return
        elif section=="Open Positions": _display_positions([p for p in positions if p.get("status") in {"executed","managing","partially_closed"}])
        elif section=="Trade Journal": _display_positions(positions)
        elif section=="Active Opportunities": cases=[c for c in cases if c.get("case_state",{}).get("lifecycle") in {"watching","planned","pending_execution"}]
        elif section=="Trading Psychology":
            cases=[c for c in cases if c.get("case_state",{}).get("behaviours")]
            categories={}
            for c in cases:
                for b in c["case_state"]["behaviours"]:categories[b["category"]]=categories.get(b["category"],0)+1
            if categories:st.dataframe(pd.DataFrame([{"Reported behaviour":k,"Occurrences":v} for k,v in categories.items()]),hide_index=True,width="stretch")
            st.caption("Reported behaviour is distinct from diagnosis or proof of financial causation. A losing trade is not automatically an execution mistake.")
        elif section=="Lessons and Playbook": cases=[c for c in cases if c.get("case_state",{}).get("lessons") or c.get("case_state",{}).get("reviews")]
        elif section=="Mentorship Centre": cases=[c for c in cases if c.get("case_state",{}).get("mentorship")]
        elif section=="Data Quality": cases=[c for c in cases if not c.get("case_state",{}).get("assessment") or c.get("case_state",{}).get("assessment",{}).get("missing_required_fields")]
        elif section=="Visual Evidence":
            assets=client.rows("journal_attachments",order="created_at.desc")
            for index,asset in enumerate(assets):
                with st.expander(asset["filename"]+" · "+asset.get("asset_role","original")):
                    st.image(client.image_url(asset),caption=asset.get("caption"),width="stretch")
                    if st.button("Prepare original download",key="download-"+asset["id"]):
                        st.download_button("Download original bytes",client.image_bytes(asset),file_name=asset["filename"],mime=asset["mime_type"],key="bytes-"+asset["id"])
            if not assets: st.info("Original screenshots are stored privately. Attach one to a case through the supported private upload link.")
            return
        if not cases:
            st.info("No matching cases yet. Describe a setup or upload a chart in ChatGPT; useful partial observations can be saved immediately.")
            return
        query=st.text_input("Search journal",placeholder="Instrument, reasoning, analysis or lesson")
        filtered=client.call("search_journal_cases",{"query":query,"limit":100})["items"] if query else cases
        if not filtered: st.info("No recent case matches. Ask ChatGPT to search the full journal.");return
        view=st.radio("View",["Table","Case detail"],horizontal=True)
        if view=="Table": st.dataframe(pd.DataFrame([{"Title":c["title"],"Instrument":c.get("symbol"),"Timeframe":c.get("timeframe"),"State":c.get("case_state",{}).get("lifecycle","observation"),"Updated":c["updated_at"]} for c in filtered]),hide_index=True,width="stretch")
        selected=st.selectbox("Open case",filtered,format_func=lambda c:c["title"]+" · "+str(c.get("symbol") or "Unknown instrument"))
        case_detail(client,selected)
    except JournalUnavailable as error:
        st.warning(str(error))
