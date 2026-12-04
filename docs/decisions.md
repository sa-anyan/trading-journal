# Engineering decisions

## 4 December 2026 — confirmation-first rebuild

The product owner approved implementation on 4 December 2026 with the amendments
below. Those amendments override conflicting text from the original audit plan.
They supersede the previous save-partial-observations-immediately UX, not its
stored history.

1. **Keep the backend; replace the frontend.** Use Next.js + TypeScript + Tailwind
   for exactly three authenticated screens. Vercel is the target host, subject to
   account access, plan eligibility and any explicit cost approval. The existing
   private Sites project/plugin continues to host MCP and the private upload/link
   flow. Preserve its IDs, audience, bridge secret and 120/minute owner rate limit.
2. **Draft means unsaved.** Draft tools only read existing context and calculate a
   card. No journal rows, strategy drafts, events, uploads or persistent draft cache
   are created before Send to TJ or an explicit typed send. Edited cards must be
   revalidated server-side. Bind confirmation payloads to the owner, draft/version
   and expected case revision; a client must not select ownership. Any necessary
   authentication/rate-limit bookkeeping is not journal capture. Avoid implicit
   linking writes in draft handlers; connection authorisation remains explicit.
3. **Seven public tools, existing internals.** Expose precisely the seven requested
   tj_* names via tools/list. Reuse old handlers internally with regression coverage.
   Update the private helper page so it still works without exposing legacy tools
   to the model. Advertise widget resources/metadata and test the requested
   text/html+skybridge/window.openai.callTool path in the actual host; never present
   a website link as proof of an in-chat widget.
4. **One truth, transactional confirmed sends.** Additive migrations extend the
   canonical records and introduce a security-invoker tj_trades view. A confirmed
   create commits its strategy proposal (if any), case metadata, projection and
   initial timeline together; confirmed updates append to the existing case and
   position with idempotency and optimistic concurrency. Image transfer is external
   to that SQL transaction: preserve the saved record and report per-image status,
   retry safely, and provide the private upload link when bytes are unavailable.
5. **Respect case versus position identity.** A case may already have multiple
   executions. Emit a row per position with both IDs; emit an idea row for a case
   with no execution. Collapse the many backend states into Idea/Active/Closed/
   Cancelled/Missed only in the read model. Saving does not imply execution; Active
   requires the user's explicit statement that a trade was taken. A partial close
   remains Active. Preserve archived records separately from the default view.
6. **Normalise conservatively.** Store enum-backed taxonomy, versioned alias rules
   and source/provenance. EU, EUR/USD, EURUSD and fiber resolve to EURUSD without
   guessing broker contract specifications. Match strategies by canonical spelling
   or a known alias; ambiguous near matches return candidates, not a silent merge.
   A genuinely new strategy is proposed on the card and created as a draft on send.
   Existing IDs, versions, explanations and ambiguous historical categories stay
   intact. Confidence is nullable and user-provided only.
7. **Notes and evidence remain distinguishable.** Preserve user_note_raw verbatim;
   store user_note_simple and ai_note_simple as separately labelled 1–3 bullets.
   Summaries do not alter the original. Draw long/short risk/reward boxes from known
   decimal levels; otherwise show Needs levels. Planned and actual levels are
   distinct; no synthetic candle data or invented missing entry/exit values.
8. **Price R is the primary dashboard measure (approved amendment).** For closed
   actual trades use supported actual entry, initial stop and exit levels for
   **R (price)**; otherwise use an explicitly user-reported result as **R (reported)**.
   Never substitute a planned target for an exit or treat an unknown outcome as
   breakeven. Monetary **R (money)** and P&L require known P&L and costs and remain
   separately labelled. Win rate, expectancy, average R, profit factor in R,
   drawdown in R and cumulative R must work without monetary P&L. Apply the same
   selected R basis consistently to KPIs and charts. Disclose price/reported/unknown
   counts and coverage on every chart (for example, 18 of 22 closed trades); a
   mixed sample must remain visibly mixed. Unknown chronology cannot fabricate a
   timed curve. Preserve decimal accounting and extend the existing server engine,
   not React formulae. Discipline tags describe association, not causal cost.
9. **London sessions and v1 reminders.** Use Europe/London as the product default
   without rewriting existing source timestamps. Version DST-aware named session
   windows; overlap takes precedence, out-of-session and unknown stay explicit.
   Show actual time open only when entry time is known; otherwise show duration
   unknown. Flag an active record stale after 24 hours without a management update
   as a product reminder, not a prediction. Do not auto-close trades.
10. **Preserve first, cut over after parity.** Phase 1 archives the exact original
    release, but physical UI removal waits for new login/read/evidence parity.
    Keep required legacy code isolated for the existing regression suite and
    recovery; remove it from the product entrypoint. No table, event or image is
    deleted. No paid monitoring, production Auth setting change or destructive
    action occurs without separate approval under the product owner's instruction.


## Approved delivery amendments — 4 December 2026

- **Host spike first:** after phase 1 and before phase 2, spend at most half a
  working day proving a minimal text/html+skybridge widget button calls
  window.openai.callTool in the real ChatGPT host, plus whether a user-uploaded
  image reaches the tool as original bytes. Report plain-English results and
  screenshots before further implementation. A standalone browser or mock bridge
  is not host proof. If the widget is unsupported or cannot be verified, propose
  a markdown draft card plus typed “send to TJ” fallback and continue that path;
  record the exact limitation. No production deployment is authorised for the spike.
- **Vertical slice first:** the next implementation phase delivers only tj_start,
  tj_draft_entry and tj_send_entry → tj_trades → a basic Next.js Trades list.
  Preserve room for the seven final tools but do not expose placeholders. The
  product owner must be able to save one real trade from ChatGPT and see it in TJ
  before dashboard, update and filter breadth is built. Never invent that trade.
- **One feature branch and PR per phase:** no main merges or production deployment
  without explicit product-owner OK. Existing December 2 deployment authorisation
  does not override this new checkpoint. Each phase report includes what now works,
  preview/screenshots, test results and at most three recommended decisions.
- **Scope guard:** only the brief's three screens, seven final tools and required
  data structures. Optional monitoring remains deferred. Record useful extras
  below instead of implementing them.

## Spike outcome and implementation path

The isolated host spike could not verify a real round trip because the available
ChatGPT browser was signed out and no test image was attached. This is unverified,
not a declaration that the platform lacks support. See host-spike.md for actual
screenshots, seven local test results and the explicit completion procedure.
The first slice will use the already-authorised markdown draft/typed-send fallback;
widget capability remains optional until host-proven. No production app was changed.

For the approved R hierarchy, price R needs actual entry, initial stop and exit
levels plus direction, **not** monetary P&L, fees or position quantity. For long it
is (exit − entry)/(entry − initial stop); for short it is
(entry − exit)/(initial stop − entry). Partial exits use a supported weighted exit
when their quantities are known; missing fill weights must not be guessed. When
price R cannot be supported, use only an explicitly user-reported R, labelled as
such. Neither planned target R nor an inferred exit can become a realised result.

## Later ideas

None added. Optional market-price monitoring remains the already-described v2,
subject to provider/cost approval; it is not part of the current slice.

## Audit evidence

- Baseline: origin/main a769fb988b758860bdc723d322f1797819ed64c8, merged PR #6.
- Read README, architecture/protocol/verification, all five migrations, gateway and
  domain modules, integration Worker/page/build/test sources, app.py and all views.
- Canonical gateway and independently hosted integration mirrors match byte for byte.
- Current Worker advertises 31 tools, only tool capabilities and no widget resource
  handlers. Current creation writes persisted drafts immediately.
- Current symbol normaliser matches stored symbols/aliases exactly; it does not
  provide the requested canonical alias catalog or strategy-name normalisation.
- Existing server metrics cover core accounting/grouped performance, not all new
  R-series, rolling, monthly and discipline dashboard aggregates.
- No application code, database migration, production setting or archive reference
  was changed for this audit. Baseline checks and final results are in the checklist.

## Development isolation approved — 4 December 2026

The user approved an isolated development schema and access functions inside the
existing Supabase project after hosted branch creation was declined. The slice
uses tj_development and a separate private development image bucket. Existing
production journal records, sign-in settings and ChatGPT app are unchanged.
The development preview uses the same verified journal account and membership.
Original-image transfer remains disabled pending the user's exact-file host test.

## Continued development and updates — 4 December 2026

The owner explicitly deferred real-chat acceptance and authorised the remaining
brief on development, with five stacked PRs, no main merge or production changes.
Stable origin is https://tjournal-slice-dev.vercel.app for web, OAuth and MCP.
Each healthy development build is reassigned to that same Vercel alias.
Updates use the same owner/case and immutable events; revision checks reject stale
cards. Partial exit fractions refer to the original position, not the remainder.
Missing final exit remains unknown, never an inferred target fill or breakeven.
24h stale means no journal update, not a market-price observation. Synthetic
fixtures are labelled and isolated, with an explicit seed/delete SQL generator.
