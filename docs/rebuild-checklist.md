# T-Journal rebuild checklist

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
