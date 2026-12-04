# T-Journal rebuild checklist

## Confirmation-first rebuild (4 December 2026)

The new build prompt starts a new delivery track; the completed December 2 work
below is preserved as historical implementation evidence. PR #6 subsequently
merged the backend/dashboard foundation into main at a769fb9. The old statements
below about main and unmerged branches describe the earlier audit, not current Git
state. Production Streamlit rendering was not verified by that merge alone.

- [x] Phase 0: Read the requested repository sources and compare to current main.
- [x] Phase 0: Record the one-page plan in rebuild-plan.md and decisions in decisions.md.
- [x] Phase 0: Receive **go**, including the five amendments recorded in decisions.md.
- [x] Phase 1: Push archive/streamlit-ui-2026-12 at a769fb9, the pre-replacement release.
- [x] Phase 1: Verify archive content and document safe UI-retirement gates in archive-streamlit-ui.md.
- [x] Phase 1: Merge approved preservation PR #7, then approved spike PR #8 after green CI.
- [x] Phase 1a: Run the time-boxed host spike and report actual access/local screenshots in host-spike.md.
- [x] Phase 1a: Prepare isolated diagnostic, seven tests and typed-send fallback; no production changes.
- [ ] Host acceptance: Signed-in ChatGPT widget/callTool round trip (public guide ready; user evidence pending).
- [ ] Host acceptance: Original user-uploaded image hash/size transfer (exact synthetic image published; user evidence pending).
- [ ] Phase 2a: Deliver only start → draft → send → tj_trades → basic Next.js Trades list.
- [ ] Phase 2a: Product owner saves one real trade from ChatGPT and sees it in TJ before breadth.
- [ ] Phase 2: Add typed taxonomy, aliases, note/drawing fields and owner-safe tj_trades.
- [ ] Phase 2: Implement atomic idempotent confirmed sends; defer updates/analytics breadth until slice acceptance.
- [ ] Analytics: R (price) first, R (reported) fallback, money separate; coverage on every chart.
- [ ] Phase 3: Expose exactly seven tj_* tools and no legacy model-visible tools.
- [ ] Phase 3: Implement editable draft/update widgets; no capture writes before send.
- [ ] Phase 3: Verify image receipts/fallback, connection/install flow and Project instructions.
- [ ] Phase 4: Build Trades, Dashboard, and Open trades and ideas with existing Auth/RLS.
- [ ] Phase 4: Demonstrate login/read/private-image parity, then retire the old main UI path.
- [ ] Phase 4: Deploy and verify the new web app; obtain separate approval for any cost or production Auth change.
- [ ] Phase 5 (deferred): Obtain provider/cost approval before monitoring v2.
- [ ] Phase 6: Verify full lifecycle, no-write drafts, widget confirmation, financial fixtures, legacy regressions, preservation and cross-owner isolation.
- [ ] Phase 6: Publish honest local/integration/host/production evidence in verification.md.

Audit baseline (4 December): Node 46 passed / 1 real-REST test explicitly skipped
without its test-service environment variable. Python 15 passed, including the 14-section AppTest regression.
The prior 47-test real REST acceptance result is historical evidence, not a claim
that it was rerun in this audit. No implementation or live migration was attempted.

## Audit (2 December 2026)

- [x] Inspect main, feature/chat-first-journal, PR #3 and PR #4.
- [x] Inspect the live schema and actual connected tools.
- [x] Establish that production has journal records to preserve.
- [x] Review legacy auth, importers, analytics, deployments and tests.

Main remains the legacy Streamlit app. PR #3 adds a separate email-keyed event
store and binary image table, plus deterministic completeness/schematic concepts.
Those extra tables are not in the live database. PR #4 supplies the deployed,
owner-ID-scoped Supabase journal and private Sites MCP gateway. Neither PR is merged.
This rebuild extends PR #4's canonical entries into cases, uses its existing
strategy versions and private images, and incorporates PR #3's append-only,
completeness and schematic requirements without creating its competing store.
The legacy strategy/trade/session tables remain readable and unchanged.

## Implementation and verification

- [x] Add case projection, immutable events, provenance, account and instrument identity.
- [x] Add transaction-safe, idempotent mutation RPCs and strategy version locking.
- [x] Implement explicit execution/fill/modification/partial-close/close lifecycle.
- [x] Implement deterministic decimal finance and grouped performance.
- [x] Implement retrieval-first completeness and targeted questions.
- [x] Implement chart schema, reconstruction, original/outcome comparison.
- [x] Implement hypothetical/empirical research with ambiguity and coverage.
- [x] Add account snapshots, configurable rule monitoring, behaviour, lessons and coaching.
- [x] Extend existing MCP tools with explicit schemas and mutation receipts.
- [x] Connect Streamlit views to the same owner-scoped records.
- [x] Preserve import paths, add receipts/export and regression coverage.
- [x] Test schema migration against an isolated PostgreSQL baseline before production.
- [x] Run unit, integration, financial, security and legacy regression checks.
- [x] Document source/runtime/deployment status and remaining platform limitations.
- [x] Push a reviewable branch and PR; keep live data and unsafe migrations protected.

The exact additive migration passed staging and is deployed with Edge v3. The private
Site update is deployed. The Streamlit source is tested; production host update and
fresh-chat discovery of expanded tools remain pending. See verification.md for
acceptance boundaries rather than treating this implementation checklist as full
product acceptance.

Production migrations and deployment claims require successful staging checks.
External market data needs an authorised provider and credentials. A generic chat
attachment does not automatically supply its original bytes to a hosted tool.
Those limitations must remain explicit rather than represented by fake data.

## Temporary development resources — acceptance and teardown

The user approved deployment only to Vercel project tjournal-slice-dev on
4 December, including its possible production label. Free-plan defaults only;
no paid add-ons or custom domain. TJ_CHAT_IMAGE_TRANSFER_VERIFIED remains false
until the user returns a passing original-image test. TJ_DEVELOPMENT_SECRET stays
only in Vercel encrypted environment variables, never in the repo or local files.

- [ ] User accepts one real ChatGPT trade saved and visible in the Trades preview.
- [ ] After host evidence returns, record widget/image pass or fail and close the
  temporary host-test Site appgprj_6b12a481b3a481919b67101f1e4f23f6; verify its
  anonymous diagnostic endpoint is unavailable. See host-test-guide.md.
- [ ] After slice acceptance, tear down only Vercel project tjournal-slice-dev
  (prj_C19ixoGvZmOIFOttjvszuogDTmu9), removing its deployments and encrypted
  development environment variables; verify preview and /mcp are unavailable.
  Use the supported project deletion flow; do not delete production resources.
- [ ] Record both shutdown results in verification.md. Preserve accepted test
  trades until a separate data-retention instruction; site teardown does not
  authorise deleting database rows, buckets or production configuration.

## Continued development authorised — steps stacked on PR #9

Acceptance is deferred by the product owner; continue on development only.
- [x] Step 0: Stable domain tjournal-slice-dev.vercel.app, TJ_PUBLIC_ORIGIN and OAuth issuer; HTTPS checks passed. Reassign only after a healthy build.
- [x] Seed 30 clearly marked synthetic development trades. No identity identifiers exported; seed returned only count.
- [x] Provide one seed/delete generator: python scripts/tj_dev_fixtures.py seed|delete --linked-account (SQL for the single linked account; no credentials).
- [x] Step 1: Draft/list/send update tools, same-case timeline, revision conflict protection, partial/full close, outcome/lesson and 24h reminder.
- [x] Step 1: CI green, screenshots, PR #10 and stable redeployment checkpoint.
- [x] Step 2: Open trades and ideas, shared detail drawer, timeline, price/reported R; PR #11, green CI and stable redeployment.
- [x] Step 3: Trades filters, notes search and strategy/instrument/setup grouping; PR #12, green CI and stable redeployment.
- [x] Step 4: Server stats, Dashboard and independent financial fixtures; PR #13, green CI, stable redeployment.
- [x] Step 5: Shared-card/edit/update widget implemented behind disabled TJ_WIDGET_HOST_VERIFIED flag; typed-send fallback retained.
- [x] Step 5: PR #14, green CI on 378b15c and stable redeployment dpl_8hhX3AJQaryYXosCJScrUoGU8A5W; HTTPS checks pass.
- [ ] User real-chat acceptance, followed by explicitly approved main merge/production release.

### Development handoff (acceptance still pending)

Stable web https://tjournal-slice-dev.vercel.app/ ; connector
https://tjournal-slice-dev.vercel.app/mcp . PRs #10 → #11 → #12 → #13 → #14
are stacked above #9, all drafts and unmerged. Main remains 68b2559.
Final code commit 378b15c has green CI. Both host flags are false, development
secret is encrypted only in Vercel, no paid add-on/custom domain enabled.
Production journal content hashes are unchanged. Thirty synthetic development
cases remain available. User real-chat/real-trade and host checks remain open;
retain both temporary resources until their acceptance/teardown conditions above.
