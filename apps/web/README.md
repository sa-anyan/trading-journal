# T-Journal development Trades preview

Only the first authenticated save-and-view screen is present. There is no mock-data
mode, account creation, dashboard, update form, importer or broker connection.

```bash
npm ci
cp .env.example .env.local
# Fill public configuration; never use a service-role key.
npm run dev -- --port 3001
npm run typecheck
npm run build
```

The browser signs into the existing Supabase account using its SDK. NEXT_PUBLIC_TJ_API_URL can be omitted for the same-origin Next.js API. It sends the
current user access token only in Authorization to the separate development API's
GET /api/trades endpoint. Ownership and membership are enforced there. A malformed
or non-development response is rejected. Sign-out clears the visible records and
invalidates that local auth session. The development preview does not change
production authentication settings or the production ChatGPT app.

Set the three NEXT_PUBLIC_* variables in .env.example for Vercel's **Preview**
environment. They are public configuration, not server credentials. Missing values
show an explicit connection-settings message rather than bypassing authentication.

## QA evidence

`npm run typecheck` and `npm run build` pass. A synthetic Playwright browser check
(`python tests/browser_smoke.py` from this directory, or its repository-root path)
exercises the actual login form with intercepted test-only auth/API responses,
checks the JWT header, trade display, verbatim notes, drawing, refresh, theme,
mobile width and sign-out. It does not bypass auth in product code or establish
live account/deployment acceptance. Screenshots are written under /tmp and clearly
identify the record as a synthetic test fixture.

## Development routes and credentials

The same preview serves /mcp (the three slice tools), /api/trades, OAuth discovery,
/oauth/register, /oauth/authorize and /oauth/token. Set server-only
TJ_DEVELOPMENT_SECRET to at least 32 random characters. Do not use a production
bridge/service-role secret. The issuer is pinned to TJ_PUBLIC_ORIGIN when set,
otherwise the server-provided VERCEL_URL; arbitrary Host headers do not choose it.

OAuth uses stateless encrypted public-client registrations, exact HTTPS ChatGPT/
OpenAI callback matching, S256 PKCE, a CSRF-protected account sign-in form, 60-second
encrypted codes and database-backed single-use consumption. Opaque access tokens
expire within the Supabase access-token lifetime or one hour. This bounded test has
no refresh-token flow: reconnect when it expires. Each native read/MCP call verifies
the actual Supabase identity and development membership. No password/token logging.

`npm test` runs OAuth/owner/confirmation/file safety fixtures without real Auth or
Supabase writes. These tests do not replace the user's live connector acceptance.

Images are gated behind TJ_CHAT_IMAGE_TRANSFER_VERIFIED=false. Until the user
proves original transfer, send receipts explicitly say not stored and return
/?upload=<saved-case-id>. That opens a private original-image chooser on the same
Trades screen, with user-JWT Storage access, canonical image checks, SHA-256, no
overwrite, checksum verification on retry and tj_slice_attach metadata recording.
The future verified file-copy path is ready behind the gate and never forwards
journal credentials to OpenAI file hosts. It refuses redirects and oversized files.

The Next.js build deliberately includes the shared contract and finance/image
modules outside apps/web. Enable sourceFilesOutsideRootDirectory in Vercel's
project settings when deploying with apps/web as the root. No source is duplicated.
