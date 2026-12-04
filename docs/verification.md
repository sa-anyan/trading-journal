# Verification and release status — 2 December 2026

## Status boundaries

| Capability | Implemented | Runtime tested | Integrated | Deployment |
| --- | --- | --- | --- | --- |
| Canonical cases, immutable events, strategy locking, revisions/retries | Yes | Real PostgreSQL/PostgREST and Node | Same owner-scoped gateway | Supabase migration and Edge v3 live |
| Deterministic money, fills, partial exits, risk, grouped performance | Yes | Numerical fixtures and relational lifecycle | Gateway and dashboard adapter | Backend live; new Streamlit UI pending host update |
| Retrieval/completeness and targeted questions | Yes | Lifecycle and real REST tests | MCP assessment contract | Server live; expanded native chat discovery needs fresh conversation |
| Original image transfer and integrity retry | Yes | Controlled fixture plus live private Storage smoke | Existing native ChatGPT attachment tool | Live; arbitrary chat photo auto-transfer unverified |
| Schematics, original/outcome comparison | Yes | Geometry/renderer tests; saved schematic in REST acceptance | Same analyses/assets; Streamlit detail | Backend live; Streamlit presentation not yet deployed |
| Research/ATR/behaviour/mentorship/account snapshots | Yes, with documented bounds | Domain tests and account snapshot REST acceptance | Case events/analyses and MCP | Backend live; no authorised market provider |
| Historical import/archive compatibility | Yes | Python regression tests; migration baseline preservation | Existing archive preserved; no automatic execution promotion | Source tested; new UI/import changes pending host update |
| Private Site/expanded 31-tool definitions | Yes | Worker build/discovery fixtures; old native tools live smoke | Existing Site identity and secret retained | Site version 2 succeeded |
| Public/multiuser product distribution | Partial foundations | Cross-owner security tests only | Owner-private deployment | Pending separate product rollout |

The current authoring conversation still exposes the original 11 native tool
schemas. New handlers are deployed and were exercised locally through the exact
shared gateway against real PostgreSQL/PostgREST; they were not all invoked through
a newly refreshed production ChatGPT tool surface. Start a fresh enabled chat to
discover them. A direct service-access probe of /mcp returned 401 at the platform
boundary; it did not establish production discovery. Native authorised tools work.

## Completed checks

- **47 Node tests passed, zero skipped**, with the loopback real REST integration
  enabled. Includes fixed-point long/short arithmetic, weighted fills and partial
  exits, unknown costs/FX, reported versus monetary R, currency/mode isolation,
  zero-denominator statistics, first-loss drawdown, lifecycle conflicts,
  original-stop/reasoning preservation, typed schemas, missing-fact questioning,
  provider unavailability, OHLC ambiguity, pre-decision ATR and seeded research.
- The relational acceptance test registers/locks a strategy, creates account and
  instrument context, saves a case and original, validates a schematic, records
  observation/plan/confirmation/fills/stop/partial/full close/review, retries safely,
  checks net 157 versus R 1.57/reported 2R, and proves a later case relabel cannot
  rewrite the frozen execution grouping. Concurrent stale writes conflict.
- Upload outage preserves the case and failed attempt. A retry stores the original;
  duplicate bytes do not duplicate assets; changed stored bytes fail integrity.
- Native Edge tests verify server-validated JWT identity, forged subject rejection,
  unlinked account denial, no native relinking, owner rate limit and private assets.
- **15 Python tests passed**, including one AppTest test rendering 14 intelligence
  sections, replay/paper missing values, date parsing, CSV/XLSX provenance and
  timezone mapping, SQLite persistence/dedup/currency, legacy strategy locking,
  owner JWT adapter and per-session authentication/logout.
- Exact historical migration chain plus the new migration passed PostgreSQL 17
  transaction, RLS, cross-user, immutable-history, strategy-lock, permission and
  preservation checks before production application.
- Synthetic staging custom-format backup restored into a separate database; the
  baseline reasoning and immutable event history were present.
- Worker build/export validation and source-mirror equality passed. CI is defined
  with pinned images and hashed Python dependencies; see the PR's actual Actions
  run for its hosted result rather than assuming local success proves CI success.

## Production evidence

Migration 20261202122947_intelligence_domain and journal-gateway **v3** are live.
Private Site source commit: ba61b142d4cbae9b721984645dfe38f217185dee.
Deployment appgdep_6b101075b8d48191abaecfaf68522035 succeeded with MCP enabled.
Audience stayed owner-only; no credentials were rotated or exposed in source.

Before/after hashes of all pre-existing entry/strategy/analysis/attachment columns
matched exactly: **8 entries, 1 strategy, 3 analyses, 0 attachments** at migration.
The live smoke then added one clearly labelled, non-trading diagnostic case and
one 68-byte PNG. The retry downloaded the stored bytes in the gateway and verified
SHA-256 equality without duplication. The diagnostic was archived through the
transactional event RPC and retained; no historical record or file was deleted.
It has no execution or P&L and contributes nothing to verified performance.
Connection status returned connected: true after deployment. Summary still showed
zero eligible actual positions/results, rather than fabricating an example trade.

All Supabase security/performance/health checks completed. The only warning was
the pre-existing disabled leaked-password protection setting; remediation is in
the operations guide. No new security warning was reported.

## Acceptance mapping

| Requested acceptance | Evidence / remaining boundary |
| --- | --- |
| Strategy registration/retrieval/versioning | Real REST draft/lock/retrieval; locked definition guard |
| Original asset transfer/retrieval | Live authorised base64 upload and checksum-verifying retry; private fallback implemented; user photo fallback UI not manually exercised this release |
| Chart intelligence/reconstruction | Stored schematic and renderer tests; no fabricated OHLC; new production Streamlit screen pending |
| Intelligent follow-up | Targeted question, partial actual facts and clarify tests; context retrieved before asking |
| Explicit execution | Real lifecycle confirmation without inferred fills; unconfirmed SQL mutations rejected |
| Stop modification | Original stop retained while current stop changed to actual-fill breakeven |
| Outcome metrics | Reconciled partial/full close and independent expected monetary/R assertions |
| Forward testing | Outcome roles and append-only conditional reviews implemented; real user's outcome-image workflow pending |
| 2R/3R/5R research | Hypothetical expectancy/frequency and supplied OHLC simulations tested; no connected provider for independent empirical market history |
| Security | RLS/owner/JWT/asset/cross-link tests; owner-private Site |
| Reliability | Duplicate request and hash recovery; concurrent stale-write conflict |
| Legacy compatibility | Baseline hashes preserved, historical schema replay and parser/archive regression checks |

## Known limitations and remaining work

- Streamlit production remains on its configured older branch until the reviewed
  code is selected/merged and its host redeployed. AppTest is not manual browser
  acceptance of a live signed-in dashboard.
- No authorised market data/broker provider, automatic broker reconciliation,
  official prop compliance certification, broker orders or background trading.
- Chart interpretation/coaching is performed by ChatGPT through tools. There is no
  independently running model worker or scheduled automatic review job.
- Screenshot-only paths are approximate. Calibrated geometry is not independent
  verified OHLC. Exact excursions, pre-decision values and favourable intrabar order
  cannot be inferred from unseen price history.
- Arbitrary ChatGPT attachment bytes are platform dependent. The private authorised
  upload fallback is required when byte transfer is absent.
- Preferences/session storage is present, but no editing UI/tool is provided yet;
  default analytics timezone is UTC and sessions remain unclassified unless an
  authorised owner configuration supplies definitions. Historical parser session
  labels retain their older fixed-clock limitations.
- New views list the latest 100 cases. Tools paginate histories/search; performance
  scans at most 10,000 cases and discloses truncation. Case exports contain bounded
  histories/asset metadata and flag truncation; original bytes are separate. No
  unlimited bulk archive export or portable full-state import exists yet.
- Workbook imports preserve raw rows/mapping/checksum in the historical archive,
  not a second copy of original XLSX bytes. Legacy importer accounting uses older
  floating-point columns and is not silently treated as verified decimal execution.
- Configured prop rules need accurate cash flows, timestamps/reset timezone and
  snapshots. No pass is claimed. Statistical uncertainty and small sample limits
  remain explicit; there is no automatic strategy rule adjustment.
- Production backup entitlement, offsite original-object backups and scheduling
  still require operator configuration/verification; staging restore is proven.

This is a working backend/platform foundation with tested dashboard source. These
remaining product/deployment boundaries mean the entire master vision is not yet
fully accepted or complete.

## 4 December 2026 — first development slice

PRs #7 and #8 merged after green verification and explicit user approval. The new
feature branch remains unmerged. Local checks pass: shared card 7/7, development
web/OAuth/image 15/15, SQL atomic save/retry, membership/owner isolation, malformed
card rejection, private image metadata, one-use OAuth codes and immutable history.
TypeScript and optimized Next.js build passed. Synthetic browser evidence does not
prove a real account login or real ChatGPT connection. Public host diagnostics are
ready for user execution; widget/original-image results remain unverified.

GitHub code-commit verification completed successfully for 221c5ce, including the
historical real PostgREST gateway checks, all migrations, slice SQL checks, Node
suites, web tests, TypeScript and optimized web build. Production journal hashes
remain identical after all three isolated development migrations.

Vercel deployment is blocked, not passed: the first separate-development-project
request was unexpectedly labelled production and was cancelled; automatic approval
review rejected retrying the documented preview form. See vertical-slice.md.

### Approved development deployment completed

After explicit project-only approval, Vercel deployment
dpl_4rMhH35sezV7qc5Hp3coLThBPAb8 is READY at https://tjournal-slice-ni9dgs8jr-saanyan.vercel.app/
from 4608e7f (all CI green). Vercel classifies this attempt as preview (target null).
No paid option or custom domain was enabled. Secret remains only in encrypted
Vercel environment variables; image transfer remains false.
HTTPS home/discovery/register/authorize checks passed; unauthenticated MCP POST
returns 401 with resource metadata, invalid token requests return 400, anonymous
Trades API returns 401. No account credentials entered and no trade written.
GET /mcp is correctly 405 for the POST-only endpoint. Real ChatGPT save/read and
original-image transfer remain user acceptance checks. Teardown of both temporary
sites is queued after the relevant acceptance evidence. See vertical-slice.md.

### Development step 1 — updates loop

Stable domain/OAuth checks pass using scripts/check_tj_https.py. The new list,
draft-update and confirmed-send tools preserve original capture and stop, append
to the existing case, reject stale revisions, retry idempotently and support
partial/full closes, outcome and lessons. Ten contract tests, fifteen web tests,
SQL update/retry/account/revision/partial-close/history checks, typecheck, optimized
build and synthetic browser smoke pass. Thirty clearly labelled fixtures seeded
only into development; only the count was returned, no account identifier exported.
Real ChatGPT acceptance is still pending. Both host flags remain off.

### Development step 2 — Open trades and detail drawer

Two screens now share the same authenticated records. Active duration, last update,
24h reminders and untaken/missed ideas are explicit. A keyboard-dismissable modal
drawer shows initial levels, original versus AI notes, immutable update timeline,
outcome, lesson and short-lived private image previews. Price/reported R is derived
server-side using the existing fixed-decimal/planned-risk engine. Four independent
R tests cover long/short, initial-stop preservation, weighted partials, unknown and
reported fallback. Fourteen Node tests, TypeScript, optimized build and synthetic
30-record desktop/mobile navigation/drawer QA pass. Screenshots are synthetic
browser fixtures generated from the same seed definition, not real account acceptance.

### Development step 3 — Trades filters and grouping

Server-side intersections cover strategy, instrument, asset class, setup, status,
outcome, session, tags, inclusive London entry-date range and notes search (including
immutable update lessons). Unknown entry dates are excluded when a date filter is
active. One pure filter module will also serve Dashboard/chat stats. Facets retain
the full authorised domain. Trades group by strategy, instrument or setup.
Seventeen contract/filter/R tests and 30-record browser checks pass, including
instrument + exact-note intersection, grouping, clear/restore and mobile width.
A local disposable SQL seed/delete check removes all thirty synthetic cases,
events and unused fixture strategies while preserving the original historical
fixture. No deployed synthetic records were deleted. See step3-filters.png.

### Development step 4 — server statistics and Dashboard

Exactly seven model-visible tools now include tj_get_stats. The authenticated
Dashboard API and chat tool use one server statistics/filter implementation. R
KPIs, equity, five breakdowns, histogram, planned/realised scatter, rolling20,
monthly, discipline and separate-currency known-money results disclose coverage.
Small samples and unknown dates/results are explicit. Independent arithmetic is
recorded in stats-fixtures.md: [2,-1,0,1.5,-.5] verifies mean .4, win40%, PF7/3,
DD1R, coverage and separate money. Twenty Node tests, seventeen web tests,
TypeScript, optimized build and 30-record light/dark/mobile browser checks pass.
The mobile table overflow found during QA was corrected with constrained panels.
Screenshots step4-light/dark/mobile.png use synthetic fixtures, not real-chat acceptance.

### Development step 5 — gated shared-card widget

Widget resources/metadata remain absent with TJ_WIDGET_HOST_VERIFIED=false. When
host-proven later, the skybridge resource renders the same structured card/markdown,
redrafts edits through existing tools and sends the same signed request ID. Capture
edits preserve authorised image references without returning expiring download URLs.
No direct journal credential or external network access exists in the widget.

Twenty-two contract/R/filter/widget tests and eighteen web/OAuth tests pass. Local
simulated bridge QA verifies no writes on load/edit, inert malicious note markup,
actual signed redraft, same request ID, dirty-card and duplicate-click guards and
update dispatch. The screenshot step5-local-widget.png is explicitly synthetic
local bridge evidence, not a real ChatGPT host pass. Complete idea → executed →
stop move → partial exit → close SQL journey preserves the same case, initial stop,
original notes and five immutable events. Host/image flags remain false. Exact
Project/connection instructions are in chatgpt-setup.md. Real acceptance is deferred.

### Final stable development deployment checkpoint

All five stacked steps have green code CI and were separately redeployed to the
stable alias after healthy builds. Final source 378b15c18a18e77143f20243c1433c9e67da70b3,
Vercel deployment dpl_8hhX3AJQaryYXosCJScrUoGU8A5W READY, preview target,
https://tjournal-slice-dev.vercel.app/ . HTTPS home, MCP challenge and OAuth
checks pass. Latest follow-up only records this checkpoint; deployed code matches.

PR stack: #9 ← #10 updates ← #11 open/detail ← #12 filters ← #13 stats ← #14 widget.
All remain drafts; main remains 68b255923831966b9f9c61c6a28ac70e5ff0c7bf. No production
ChatGPT app, production Auth setting or production journal table was changed.
Production hashes after development updates/seeding still match the baseline for
9 entries, 1 strategy, 3 analyses and 1 attachment. No identity identifiers were
exported for seeding; the authorised single-account private seed returned count 30.

Vercel metadata confirms encrypted TJ_DEVELOPMENT_SECRET; TJ_PUBLIC_ORIGIN is
https://tjournal-slice-dev.vercel.app; TJ_WIDGET_HOST_VERIFIED=false and
TJ_CHAT_IMAGE_TRANSFER_VERIFIED=false. No paid option/custom domain enabled.
Real ChatGPT OAuth completion, original upload bytes and first real trade remain
unverified and deferred by the owner. Local simulated-host evidence does not
change either flag. Both temporary resources stay up for the pending tests.
