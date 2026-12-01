# Trading Journal Tools

Private site: https://trading-journal-tools.saanyan002.chatgpt.site

MCP endpoint: https://trading-journal-tools.saanyan002.chatgpt.site/mcp

Sites project: `appgprj_6b0eb04da5dc81918306f9d2e97508d6`

Plugin: `plugin_asdk_app_sites_75e2974033a481918d18c564d029a84c`

## Use

Enable Trading Journal Tools in a fresh chat if its newly installed tools are
missing in an existing chat. Ask: “Save this chart as a journal entry and add your
observations.” Draft chart interpretations are separate from confirmed trade facts.
Use the private page to attach original screenshots when the chat client cannot
transfer file bytes. The page shows counts, recent entries, screenshots and analyses.

A matching verified ChatGPT email is linked to the existing verified Supabase
account. Otherwise the private page provides a one-time sign-in form to authorise
the link. Passwords and user access/refresh tokens are not stored.

## Architecture

Sites authenticates callers and supplies a stable site-scoped subject and verified
email. The Worker constructs the gateway identity itself; tool arguments cannot
select an owner, table, SQL query or backend URL.

The server-only `JOURNAL_GATEWAY_KEY` is configured as a Sites runtime secret.
Supabase stores only its SHA-256 digest in `journal_gateway_config`. The Edge
Function checks that credential before resolving a subject to a Supabase account.
`journal_chatgpt_links` stores the subject hash and linked account ID; neither table
is accessible to anonymous or native authenticated Data API clients.

The Edge Function uses Supabase's built-in service-role credential, which bypasses
RLS. Every journal query and mutation therefore explicitly includes the resolved
owner, and composite foreign keys prevent cross-user entry/strategy links. The
owner-parameter summary RPC is executable only by `service_role`.

The Edge Function's platform JWT check is disabled because this is a server-to-server
endpoint authenticated with the high-entropy bridge credential. Missing or invalid
credentials are rejected before any identity resolution or journal operation.
Service-role keys never leave Supabase or appear in Site/browser source.

Original screenshots stay in private storage. File signatures are checked and
content hashes prevent duplicate uploads. The image proxy checks ownership before
obtaining a short-lived Supabase signed URL. No deletion operation is exposed.

## Source, checks and deployment

This directory mirrors the pushed Sites source. `core.js` must be identical to
`supabase/functions/journal-gateway/core.js`; the Site bundles its schemas and
validators, while privileged database operations run only in the Edge Function.

```sh
npm ci
npm test
npm run build
```

Preserve the existing Sites project identity and private audience. Push the exact
source commit before saving/deploying a build. Deployment archives contain
`.openai/hosting.json` and `dist/server/index.js`. Supabase Edge Function source is
deployed separately from `supabase/functions/journal-gateway/`.

Never commit credentials. Rotating the bridge secret requires updating its digest
in Supabase and its Sites runtime secret together, then deploying a saved Site version.

## Validation

- Twelve Node checks passed for schemas, owner scoping, duplicate request conflicts,
  stale updates, draft defaults, image signatures, trusted identity, anonymous denial,
  browser origin checks, MCP discovery and browser-script syntax.
- The built Worker was imported and verified to export `default.fetch`.
- Live gateway checks passed for verified-account resolution, empty journal summary,
  unlinked caller denial, invalid credential denial and owner-spoof rejection.
- Sites confirmed successful private publication with MCP support and secret revision 1.
- The plugin is installed, but a native tool call could not be verified in the authoring
  chat because its new tools were not yet available there.
- Actual image upload/download, arbitrary ChatGPT attachment transfer and a complete
  browser flow have not been verified. No synthetic trade or screenshot records were saved.

The existing Supabase leaked-password-protection warning remains:
https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection.
