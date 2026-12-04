# Phase 1 — preserved Streamlit release

4 December 2026. No application files, tables, rows, images, Auth settings or
production deployments were changed in this phase.

## Recovery reference

- Annotated tag: `archive/streamlit-ui-2026-12`, pushed to origin.
- Exact source commit: `a769fb988b758860bdc723d322f1797819ed64c8`.
- Source browser: https://github.com/sa-anyan/trading-journal/tree/archive/streamlit-ui-2026-12
- The tag's entire Git tree matches the original release, including app.py,
  views, legacy importers, authentication, migrations, gateway, tests and locks.
- Local secrets and databases are excluded. This is a source recovery point,
  not a database or private-image backup; it does not alter Supabase backup policy.

To inspect or run the old UI independently of the new feature branch:

```bash
git fetch origin --tags
git worktree add --detach ../tjournal-streamlit-archive archive/streamlit-ui-2026-12
```

Follow that checkout's README for Python 3.12 and dependencies. Supply credentials
through its untracked local/host secrets configuration. Never copy credentials into
the archive or replace a live database while testing recovery.

## Retirement inventory and gate

| Current area | What happens when replacement parity passes |
| --- | --- |
| app.py and views/*.py | Leave the new product entrypoint; preserve the exact original in the archive |
| Streamlit-only styling/auth/adapter code | Isolate with the legacy UI rather than importing it into Next.js |
| Legacy importer/parser/persistence code and regression fixtures | Retain for recovery and historical regressions; no importer screen in the new three-screen product |
| Canonical Supabase schema, events, private images and JS finance | Keep in place; extend additively in later approved phases |
| 31 public MCP tool names | Remain unchanged during preservation/spike; narrow only in the ChatGPT implementation phase, with legacy handlers internal |

No physical UI move or removal has happened yet: new login, canonical/historical
reads and private-image access must work first. Keeping the main app path stable
also lets the existing Python regression suite continue to run while the vertical
slice is developed. There is no duplicate data model or new archive database.

## Verification

- Tag resolves to the exact source commit and identical full tree.
- Entrypoint, view, auth, pinned dependencies and CI files exist in the tag.
- Local `.streamlit/secrets.toml` and `data/journal.db` are not tracked in it.
- Phase 1 changes relative to the preserved release are documentation only.
- Baseline phase-0 tests: Node 46 passed, 1 real REST test explicitly skipped;
  Python 15 passed. No application change required a new regression run here.

The product owner's merge/deployment checkpoint remains in force. This archive tag
is published, but the phase PR is not merged and no production release is made.
