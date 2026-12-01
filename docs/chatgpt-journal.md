> **Superseded in part.** This page describes the v1 foundation from PR #4. The
> v2 tool contract, the case/trade model and the Streamlit pages are described
> in [architecture](architecture.md), [tool reference](tool-reference.md) and
> [ChatGPT protocol](chatgpt-protocol.md). The v1 tables below remain in use.

# Screenshot-based Trading Journal

## Backend foundation

The Supabase project is `qsislwwqnayfczbdrucb` (`trading-journal`, London).
The migrations in `supabase/migrations/` provide the backend for the private
ChatGPT plugin at https://trading-journal-tools.saanyan002.chatgpt.site.
The site displays the new journal records; existing Streamlit screens still use
the legacy tables. See `integrations/chatgpt/README.md` for connection and deployment.

The user requested a clean start on 1 December 2026. The one-time reset clears
the legacy journal records, keeping the Supabase project and sign-in accounts.
The additive migration is separate from that destructive reset.

The live reset removed 10 legacy trades, one session, two strategies and two
strategy versions. All journal tables were verified empty afterwards; the single
sign-in account was retained. The `journal-charts` bucket is private.

Database checks in `supabase/tests/journal_foundation.sql` exercise ownership,
cross-user links, image metadata paths, duplicate requests, revision conflicts,
anonymous access and separate currency summaries. They run in a transaction and
roll back their fixtures. They do not test ChatGPT file transfer or actual image
upload/download or transfer of arbitrary ChatGPT attachments.

| Record | Purpose |
| --- | --- |
| `journal_strategies` | Named, versioned strategy definitions with structured rules |
| `journal_entries` | Draft chart notes, trade records and reviews; optional strategy link |
| `journal_attachments` | Original screenshots in private `journal-charts` storage |
| `journal_analyses` | Append-only chart observations and reviews, including uncertainties |

All four tables enforce ownership using Supabase Auth and row-level security.
Composite foreign keys prevent linking another user's strategy or journal entry.
Screenshots use `<owner UUID>/<entry UUID>/<content hash>.<extension>` paths. Uploads are
limited to PNG, JPEG and WebP images up to 20 MiB; originals cannot be overwritten
through the authenticated Storage API. A future deletion tool must remove Storage
objects before deleting their entry; deleting metadata does not delete file bytes.

Entries and strategies have server-incremented `revision` values. Update tools
must filter by both ID and expected revision, and return a conflict if no row is
updated. Retried entry/analysis creates should reuse `client_request_id` and look
up the existing record on a uniqueness conflict instead of creating a duplicate.

## Intended ChatGPT workflow

1. The user attaches a chart screenshot to ChatGPT with any trade context.
2. ChatGPT describes the chart and identifies uncertain or unreadable fields.
3. A tool creates a draft entry. The original image can be attached through the
   private upload page, or through a tool if the client has authorised access to its bytes.
4. ChatGPT saves its observations and links the entry to an existing strategy, or
   creates a versioned strategy when the user asks for one.
5. Later screenshots and notes update the same entry using its ID and revision.
6. Dashboard tools read the persisted records and return current summaries.

Chart interpretation is saved separately from execution facts. Unknown values stay
null. A chart alone must not imply that an order filled, a position closed, or a
profit was realised. Entries default to draft. `journal_dashboard()` includes P&L
only for confirmed trade records with reported P&L and groups totals by currency.
It never adds USD and GBP amounts together. The gateway uses the server-only
`journal_gateway_summary()` aggregate with the resolved owner ID.

## Published MCP tool contract

| Tool | Behaviour |
| --- | --- |
| `get_connection_status` | Check whether this ChatGPT identity is linked to a journal account |
| `create_journal_entry` | Save a draft with optional symbol, timeframe, strategy, notes and request ID |
| `update_journal_entry` | Update a record by ID and expected revision; report stale updates |
| `list_journal_entries` | Filter and paginate the caller's entries |
| `get_journal_entry` | Return entry, strategy, image references and analysis history |
| `attach_chart_image` | Save original image bytes as base64 (up to 5 MiB), inspect file signatures and prevent duplicate files |
| `get_chart_upload_link` | Return the private upload page for an entry (up to 20 MiB) |
| `add_chart_analysis` | Append observations, uncertainties and model provenance |
| `create_strategy` / `list_strategies` | Create a named version or find existing definitions |
| `get_dashboard_summary` | Read counts and confirmed results grouped by currency |

Sites has published the plugin and reports it already installed. Its tools were
not available in the authoring chat; start a fresh chat with Trading Journal Tools
enabled if needed. No deletion tools are exposed.

Sites supplies the authenticated caller identity. The gateway links it to an
existing verified Supabase account by matching verified email, or through an
explicit sign-in form. Tool arguments cannot choose an owner. The server-only
Edge Function uses its built-in service-role credential, so every journal query
and mutation is explicitly scoped to the resolved owner. Native authenticated
Data API clients remain protected by per-user RLS.

ChatGPT attachments also require an explicit authorised file-transfer capability.
Seeing an image in a conversation does not give a hosted MCP server its bytes
or a permanent download URL. Automatic transfer of arbitrary chat attachments has
not been verified. Use the private upload page when the client cannot supply
original bytes. Do not fabricate base64 or store expiring chat attachment URLs
as the journal's permanent image archive.

The existing Streamlit screens continue to use the legacy CSV-backed tables.
They need an adapter or updated screens before they can display the new records.
