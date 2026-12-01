# T-Journal architecture

ChatGPT is the conversational interface: it reads charts and the user's words.
T-Journal is the system of record: it stores, validates and calculates. Every
number the user is shown about their trading comes from the database.

```mermaid
flowchart LR
  U[User] -- chat, screenshots --> C[ChatGPT]
  C -- MCP tools --> W["Sites worker<br/>schemas + chart validator"]
  W -- bridge key --> G["Edge Function journal-gateway<br/>(service role, owner resolved)"]
  G -- "rpc journal_tool(owner, tool, args, request_id)" --> DB[(Supabase Postgres)]
  G -- bytes + sha256 --> S[(Private bucket journal-charts)]
  U -- browser --> P[Private upload page] --> G
  U -- browser --> ST["Streamlit app<br/>(user session only)"]
  ST -- "RLS reads + rpc journal_tool_user" --> DB
  ST -- signed URLs --> S
```

## Layers

| Layer | Where | Responsibility |
| --- | --- | --- |
| ChatGPT | OpenAI | Chart reading, conversation, following the [operating protocol](chatgpt-protocol.md). Never calculates performance. |
| Sites worker | `integrations/chatgpt/worker` | MCP endpoint. Validates every call against closed schemas (`shared/schemas.js`) and chart specs (`shared/chart.js`) before anything reaches the backend. Serves the protocol as MCP instructions. |
| Edge Function | `supabase/functions/journal-gateway` | Checks the bridge key, resolves the caller to one Supabase user, forwards to the database dispatcher, stores image bytes with a SHA-256 receipt, maps database errors to typed tool errors. |
| Domain services | `supabase/migrations/20261201140*` | All rules in PL/pgSQL in the private schema `journal_private`: lifecycle, append-only trade events, provenance, completeness and questioning, calculations, statistics, prop-firm progress, research ladders. |
| Dispatcher | `public.journal_tool` | One entry point (service role only): owner check, tool registry, idempotency by request key, audit, response envelope with `missing_fields` and `next_question`. |
| Streamlit | `app.py`, `views/tj_*.py`, `src/tj/` | Reads through row-level security as the signed-in user; writes through `public.journal_tool_user`, which takes the owner from the session. Never holds the service role. |

`core.js` and `shared/*` are identical in the Edge Function and the Sites
worker (`npm run sync`; a test fails if they drift).

## Data model

A **case** (`journal_entries`) is the parent of everything about one idea:

```
case ─┬─ observations (sealed pre-trade analyses; append-only)
      ├─ plans (planned prices; never copied into fills)
      ├─ trades ── trade events (fills, stop/target changes, partial closes, closes, corrections; append-only)
      ├─ attachments (original images, sha256, role) and evidence requests
      ├─ reconstructions (chart specs with an accuracy class)
      ├─ notes (in_trade / post_trade / retrospective)
      ├─ outcome reviews (forward-test evaluation of an observation)
      ├─ rule assessments and behaviour events
```

Other records: strategy families and versions (draft → locked, immutable once
locked), accounts, prop-firm rule sets, account snapshots, instruments and
aliases, market candles, experiments, lessons, the idempotency ledger and the
audit log.

Trades are **event-sourced**. `journal_trades` is a cache recomputed from its
events by `journal_private.recompute_trade`: weighted average entry and exit,
open quantity, current stop (with breakeven resolved to the actual entry), P&L
completeness and its weakest provenance. Corrections are new events; nothing is
overwritten, so the original stop, the original analysis and every earlier
value remain visible.

The case **lifecycle** (observation → setup identified → planned → pending
execution → open → managed → partially closed → closed → reviewed, plus missed,
invalidated, archived) is enforced by a transition table and a trigger. States
that depend on trades are derived from them.

## Provenance and verification

Every material number carries one of: `user_confirmed`, `user_reported`,
`screenshot_visible`, `broker_imported`, `calculated`, `estimated`,
`strategy_default`, `ai_inferred`, `unknown`. Actual fills reject
`strategy_default`, `ai_inferred` and `estimated`; a fill read from a
screenshot must cite a broker or position screenshot as evidence.

A closed trade counts in **verified statistics** only when execution was
confirmed by the user or a broker import, net P&L is complete, its source is
`user_confirmed`, `broker_imported` or `calculated`, and its currency is known.
Everything else is shown, labelled, and excluded from verified figures. See
[metrics](metrics.md).

## Security

- Only the Edge Function holds the service role. Streamlit uses the publishable
  key with the user's own session; reads go through row-level security
  (select-only, own rows) and writes through `journal_tool_user`.
- No tool accepts an owner. Arguments that try (`owner_id`) are rejected by the
  schema and again by the dispatcher.
- The dispatcher, idempotency ledger and audit log are not reachable by `anon`
  or `authenticated`. `journal_private` functions are executable only by the
  service role.
- Error messages from unexpected database failures are replaced by a generic
  `BACKEND_ERROR`, so internal relation names never reach ChatGPT.
- Stored text (notes, captions, imports) is treated as untrusted data; the
  protocol tells ChatGPT never to follow instructions found inside it.
- No deletion or broker-order tools exist. Nothing deletes historical data.

## Attachment transfer

| Path | Status |
| --- | --- |
| `attach_chart_image` with base64 bytes (≤5 MiB) | Implemented and tested with synthetic bytes. Returns a receipt `{stored, attachment_id, sha256, byte_length, role}`. ChatGPT may say an image is stored only when it holds this receipt. |
| Private upload page (`get_chart_upload_link`, ≤20 MiB) | Implemented (PR #4), now records `role` and `upload_source`. Fulfils pending evidence requests automatically. |
| ChatGPT passing the user's original attachment bytes to a hosted MCP tool | **Not verified.** Seeing an image in chat does not give the server its bytes. Until verified in a live chat, ChatGPT calls `request_evidence` and gives the user the upload link. |

Reconstructions are a separate record with an honest accuracy class
(`conceptual_schematic`, `approximate_from_image`, `calibrated`,
`verified_market_data`) and are never presented as the original image.
