# T-Journal

A private trading intelligence journal: discuss charts and decisions in ChatGPT,
retain evidence in Supabase, and review the same cases in Streamlit.

The December rebuild extends the existing journal. Observations, plans, actual
executions, simulations and account screenshots remain distinct. Monetary accounting
uses deterministic decimal arithmetic; unreadable or missing facts remain unknown.

- [Architecture and data model](docs/architecture.md)
- [ChatGPT operating protocol](docs/chatgpt-journal.md)
- [Deployment, backups and troubleshooting](docs/operations.md)
- [Verification and release status](docs/verification.md)
- [Implementation checklist](docs/rebuild-checklist.md)

Private connection/upload page: https://trading-journal-tools.saanyan002.chatgpt.site

Plugin: https://chatgpt.com/plugins/plugin_asdk_app_sites_75e2974033a481918d18c564d029a84c

## Run

Use Python 3.12 and configure your verified account and allowlist as described in
the operations guide. Never commit credentials.

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install --require-hashes -r requirements.lock
streamlit run app.py
```

Canonical data uses the signed-in user's JWT. The optional legacy archive uses
SQLAlchemy with DATABASE_URL or local SQLite. Streamlit Cloud local storage is not
durable. Ownerless legacy archives are restricted to the configured legacy owner.

## Verify

```bash
python -m unittest discover -s tests -p 'test_*.py' -v
npm ci --prefix integrations/chatgpt
npm test --prefix integrations/chatgpt
npm run build --prefix integrations/chatgpt
```

The real PostgreSQL/PostgREST acceptance test needs the disposable loopback setup
in the operations guide; without it that test explicitly skips. CI provisions it.
Source tests do not prove that a Streamlit production deployment has updated.
