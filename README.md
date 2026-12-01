# T-Journal

An automated trading journal run through ChatGPT. ChatGPT reads your charts and
your words; T-Journal stores, validates and calculates. Every statistic comes
from the database, every material number records where it came from, and a
chart is never mistaken for an executed trade.

- **ChatGPT plugin** (`integrations/chatgpt`, Edge Function `supabase/functions/journal-gateway`):
  63 tools covering strategies, cases, observations, plans, executions, stop and
  target management, closes, corrections, accounts and prop-firm rules,
  behaviour, outcome reviews, research experiments and lessons.
- **Database** (`supabase/migrations`): the authoritative domain logic in
  PostgreSQL, with row-level security, append-only histories, idempotent writes
  and an audit log.
- **Streamlit app** (`app.py`): Command Centre, Observations, Trade Journal,
  Strategy Intelligence, Research Lab, Psychology, Account Intelligence,
  Lessons, Data Quality and Imports. The original replay lab is kept under
  “Legacy replay lab”.

| Read | For |
| --- | --- |
| [Architecture](docs/architecture.md) | Layers, data model, security, attachment transfer |
| [ChatGPT protocol](docs/chatgpt-protocol.md) | How ChatGPT should use the tools, with worked examples |
| [Tool reference](docs/tool-reference.md) | Every tool and its arguments (generated) |
| [Metrics](docs/metrics.md) | Metric definitions, provenance, verified statistics, strategy schema |
| [Deployment](docs/deployment.md) | Deploy order, environment, troubleshooting, status matrix |
| [Testing](docs/testing.md) | Running the SQL, Node and Python suites |

## Run locally

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
streamlit run app.py
pytest
```

---

## Legacy replay lab (v0.6)

A private-first TradingView strategy research lab built with Python, Streamlit,
SQLite, pandas and Plotly.

## v0.6 visual upgrade

- Premium dark navy / gold design language
- Refined sidebar, cards, forms, upload areas and tables
- Green = profitable; red = losing
- Asset-class colour semantics:
  - commodities = gold
  - forex = blue
  - indices = purple
  - crypto = cyan
- Premium equity curves with area fills
- Sign-coloured P&L charts
- Win/loss time scatter plot
- Sample-size bubble plot
- Diverging green/red day × hour heatmap
- Asset-class overview
- Streamlit Cloud theme configuration
- Git-safe ignore rules for local databases and secrets

## Run

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
streamlit run app.py
```

## Cloud note

`data/journal.db` is excluded from Git. Streamlit Community Cloud's local
filesystem is not a durable production database. Use PostgreSQL/Supabase before
relying on the cloud deployment as the only copy of your journal.

## Recommended Git workflow

- `main`: stable deployed app
- `develop`: ongoing improvements
- feature branches: larger experimental changes
