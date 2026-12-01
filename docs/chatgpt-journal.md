# Screenshot-based Trading Journal

## Backend foundation

The Supabase project is `qsislwwqnayfczbdrucb` (`trading-journal`, London).
The migration in `supabase/migrations/` adds a backend for a ChatGPT integration.
It does not install a plugin or replace the existing Streamlit screens.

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
upload/download, which depend on the integration that is still to be built.

| Record | Purpose |
| --- | --- |
| `journal_strategies` | Named, versioned strategy definitions with structured rules |
| `journal_entries` | Draft chart notes, trade records and reviews; optional strategy link |
| `journal_attachments` | Original screenshots in private `journal-charts` storage |
| `journal_analyses` | Append-only chart observations and reviews, including uncertainties |

All four tables enforce ownership using Supabase Auth and row-level security.
Composite foreign keys prevent linking another user's strategy or journal entry.
Screenshots use `<owner UUID>/<entry UUID>/<random filename>` paths. Uploads are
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
3. A tool creates a draft entry and transfers the original image to private storage.
4. ChatGPT saves its observations and links the entry to an existing strategy, or
   creates a versioned strategy when the user asks for one.
5. Later screenshots and notes update the same entry using its ID and revision.
6. Dashboard tools read the persisted records and return current summaries.

Chart interpretation is saved separately from execution facts. Unknown values stay
null. A chart alone must not imply that an order filled, a position closed, or a
profit was realised. Entries default to draft. `journal_dashboard()` includes P&L
only for confirmed trade records with reported P&L and groups totals by currency.
It never adds USD and GBP amounts together.

## First MCP tool contract (planned)

| Tool | Behaviour |
| --- | --- |
| `create_journal_entry` | Save a draft with optional symbol, timeframe, strategy, notes and request ID |
| `update_journal_entry` | Update a record by ID and expected revision; report stale updates |
| `list_journal_entries` | Filter and paginate the caller's entries |
| `get_journal_entry` | Return entry, strategy, image references and analysis history |
| `attach_chart_image` | Transfer an authorised attachment, validate the image and save private storage metadata |
| `add_chart_analysis` | Append observations, uncertainties and model provenance |
| `create_strategy` / `list_strategies` | Create a named version or find existing definitions |
| `get_dashboard_summary` | Call the caller-scoped `journal_dashboard()` RPC |

These names describe the next integration, not installed callable tools.
The deployed MCP service must authenticate callers and use their Supabase identity
for RLS. A ChatGPT user ID is not automatically a Supabase Auth user ID. Account
linking is required; never trust an `owner_id` supplied in tool arguments.

ChatGPT attachments also require an explicit authorised file-transfer capability.
Seeing an image in a conversation does not give an arbitrary MCP server its bytes
or a permanent download URL. Verify the selected host's file support and implement
that transfer before promising screenshot ingestion. Do not store expiring chat
attachment URLs as the journal's image archive.

The existing Streamlit screens continue to use the legacy CSV-backed tables.
They need an adapter or updated screens before they can display the new records.
