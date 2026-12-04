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

The browser signs into the existing Supabase account using its SDK. It sends the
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
