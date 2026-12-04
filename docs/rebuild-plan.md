# T-Journal confirmation-first rebuild — phase 0 plan

4 December 2026. Audited main at `a769fb988b758860bdc723d322f1797819ed64c8`.
Status: approved with amendments on 4 December 2026. Phase 1 and the host spike
are authorised; every merge and production deployment needs a separate OK.

**Recommendation:** Next.js, TypeScript and Tailwind for a new three-screen web
app on Vercel; keep Supabase and the existing private Sites MCP server. The new
frontend displays server-computed results and does not replace the finance engine.

## What the audit established

The canonical schema, event transactions, decimal calculations, identity bridge,
image integrity/recovery and existing tests are reusable. The integration mirror
matches the canonical gateway source. The current workflow saves partial drafts
immediately, exposes 31 tools and has no MCP widget resources. Alias matching is
limited to registered exact aliases. Taxonomy, verbatim/simplified note separation,
position boxes and several requested dashboard aggregates still need implementation.
The prior release was merged to main; its Streamlit runtime was not fully verified.

## Phases and exit criteria

| Phase | Work and evidence required |
| --- | --- |
| 0 — Audit/plan | Approved. Record the product owner’s amendments in decisions.md. |
| 1 — Preserve | Push `archive/streamlit-ui-2026-12` at the audited pre-replacement release; prepare an isolated legacy area. Keep the current UI usable until replacement login and historical/canonical read parity pass. |
| 1a — Host spike | Before phase 2, time-box to half a day. Test the skybridge button/callTool round trip and original chat image transfer in real ChatGPT. Report screenshots and exact evidence. Use markdown cards with typed send if the widget cannot be established. No production deployment. |
| 2 — Thin vertical slice | Only tj_start + tj_draft_entry + tj_send_entry, the minimum additive taxonomy/note/drawing data, atomic confirmed send, tj_trades view and a basic authenticated Next.js Trades list. Preserve owner/case/position identity. Demonstrate one real user-confirmed trade saved from ChatGPT and visible in TJ before breadth. No dashboard, updates or advanced filters yet. |
| 3 — ChatGPT completion (after slice) | Expose only `tj_start`, `tj_draft_entry`, `tj_send_entry`, `tj_list_open`, `tj_draft_update`, `tj_send_update`, `tj_get_stats`. Keep legacy handlers internal. Build editable Apps SDK draft/update cards, position boxes and Send to TJ buttons; support typed confirmation. Drafts cause no journal, strategy, event or image writes. Return explicit stored/missing/failed image receipts. Keep instructions below 150 words and provide exact Project setup text. Verify widget callbacks in an actual supported host before claiming acceptance. |
| 4 — Dashboard/web completion (after slice) | Build exactly Trades, Dashboard, and Open trades and ideas; shared detail drawer, filters/grouping, light/dark themes, same Supabase account and RLS. Show unknowns and verbatim versus AI notes distinctly. Verify login, sign-out, historical visibility and private images before removing Streamlit from the main app path. Prepare Vercel deployment and verify the resulting runtime. |
| 5 — Monitoring v2 | Deferred. No scheduler, provider subscription or paid service without an approved provider/cost proposal. v1 lists open trades on start/return and flags stale updates. |
| 6 — Acceptance/release | Run legacy and new tests plus no-write-before-confirmation, duplicate-click, concurrent-update, image-failure, cross-owner and complete idea → active → management → closed journeys. Verify dashboard numbers against independent fixtures; separate local, integrated, host-tested and deployed evidence. |

## Keep and retire

Keep every table, stored row, original image, immutable timeline, strategy version,
owner relationship and finance regression. Do not merge similar historical strategy
records or promote old ideas/imports into actual trades. Retire the 15-section
Streamlit navigation, importer UI and old exposed MCP list only after replacement
parity. Isolate legacy Python/UI files needed for recovery and regression tests;
the archive reference retains the exact original layout. No data/table deletion.

## Defaults and open dependencies

Use Europe/London with DST-aware session rules, editable suggested categories and
explicit unknowns. Mark stale after 24 hours without a management update as a
review reminder, never a market/SL/TP conclusion. Use R (price) from known actual levels first, then R (reported), labelled separately.
R-based win rate/expectancy/average/profit factor/drawdown/equity do not need P&L.
Money metrics need known P&L/costs. Every chart discloses coverage; ideas and unknown
outcomes never become breakeven.

No product questions block phase 1. Before production cutover I will establish the
existing Vercel account/project and permitted plan, prepare the deployment, and
request approval only for any required cost or production Auth configuration change.
Apps SDK widget support, Project-level app availability and original-photo transfer
must be tested rather than assumed. The existing private upload flow remains the
fallback; a phrase cannot install or authorise an app.

## Delivery checkpoints

Use one feature branch/PR per phase. No main merge or production deployment without
the product owner's OK. Report capability, preview/screenshots, tests and up to
three decisions with recommendations at every checkpoint. Keep additions within
the brief; record extras only under Later ideas in decisions.md.
