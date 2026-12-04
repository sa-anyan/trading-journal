# Engineering decisions

## 4 December 2026 — confirmation-first rebuild

These decisions are proposed from the repository audit. Implementation starts only
after the product owner approves the plan with **go**. They supersede the previous
save-partial-observations-immediately UX, not its stored history.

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
8. **Server computes all analytics.** Extend the existing finance/statistics domain
   rather than implementing formulae in React or SQL projections. Separate actual,
   simulated, reported-only and unknown samples. Missing monetary-risk/P&L facts
   do not become verified R through a reported target. R and currency curves use
   supported closed-trade facts and chronological exits; disclose coverage and
   undefined denominators. Discipline tags describe association, not causal cost.
   All filters apply to KPIs and charts consistently.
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
