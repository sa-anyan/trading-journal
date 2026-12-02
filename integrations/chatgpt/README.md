# Trading Journal Tools integration

Private Site: https://trading-journal-tools.saanyan002.chatgpt.site

MCP: https://trading-journal-tools.saanyan002.chatgpt.site/mcp

Site: `appgprj_6b0eb04da5dc81918306f9d2e97508d6`

Plugin: `plugin_asdk_app_sites_75e2974033a481918d18c564d029a84c`

The Worker exposes 31 schemas from core.js/domain/schemas.js, forwards trusted
Sites identity through the server-only JOURNAL_GATEWAY_KEY, and serves the private
account-link/upload page. Preserve Site identity, audience and runtime secret.

Canonical source is supabase/functions/journal-gateway. Run
`python scripts/sync_journal_gateway.py` at the repository root to update the
integration mirror. CI checks equality. The same pure domain engine runs in Deno,
the Worker bundle and Node tests.

```bash
npm ci
npm test
npm run build
```

Package `.openai/hosting.json` and **dist/server/index.js** in the deployment tar.
Push the exact Site source commit before saving/publishing its artifact. Use the
existing private publication operation. Never embed credentials in source/builds.

The Edge platform JWT check is disabled because the function implements bridge
authentication or verifies a linked Supabase user JWT itself. The service-role key
stays in Edge runtime. Automatic arbitrary ChatGPT photo transfer is not assumed:
use authorised bytes or the private upload fallback. Original assets stay in
Supabase Storage; there is no duplicate D1/R2 journal.

The parent repository documents architecture, operating protocol, verification,
accounting definitions, migration and deployment in its docs directory.
