# First save-and-view development slice

This feature branch implements only tj_start, tj_draft_entry and tj_send_entry,
the development tj_trades view and one authenticated Trades screen. No production
ChatGPT app update or dashboard release is included. PRs #7 and #8 were approved
and merged in that order after their verification passed.

## User acceptance

Preview: https://tjournal-slice-ni9dgs8jr-saanyan.vercel.app/

Connector: https://tjournal-slice-ni9dgs8jr-saanyan.vercel.app/mcp

Use these exact hostnames for the test; alternate aliases are not the OAuth issuer.

1. Open https://tjournal-slice-ni9dgs8jr-saanyan.vercel.app/ and sign in with your existing linked journal account.
2. In ChatGPT, add a separate custom MCP connection named T-Journal Development,
   using https://tjournal-slice-ni9dgs8jr-saanyan.vercel.app/mcp. Choose OAuth and sign in with the same
   journal account. Keep the production Trading Journal Tools connection separate.
3. In a new chat select the development connection and type: "Use tj_start."
4. Provide one real trade, for example: "Draft this for TJ: [instrument],
   [long/short], [idea/open/closed], entry [price], initial stop [price],
   target [price], exit [price if known]. My exact notes: [your own words]."
   State whether you actually took the trade. Omit unknown values.
5. Review the returned card. Correct errors before saving. Then type:
   "Send to TJ. I confirm saving this exact draft." Approve the tool call if asked.
6. Open the returned trade link, or refresh the preview's Trades list. Check the
   instrument, levels, status and your original notes. Repeating the same send
   must return the same saved trade, not another row.
7. Images remain explicitly unstored until the host test proves original transfer.
   Use the saved trade's private upload link if needed; sign into the same account
   and choose the original image. No image is claimed saved before its receipt.

Connection tokens last up to one hour; reconnect if the development test expires.
The prototype supports existing linked accounts, not account registration.

## Shared draft and isolation

The structured card, markdown renderer and signed request ID share one contract.
A future widget can render the same card and call the same confirmed send. Drafting
has no persistence dependency; only confirmed send creates a case, immutable event,
strategy (if proposed) and view projection in one transaction. Original user notes
are preserved separately from simplified user and AI notes.

The approved tj_development schema is isolated within the existing project.
Production journal rows and sign-in settings are unchanged. Public RPC wrappers
run with caller rights; privileged bodies are in the private development schema,
check the verified owner and existing membership, and enforce idempotency.
The private journal-slice-dev bucket requires that same account and saved case.
No service-role key is used by the preview. OAuth uses PKCE, one-use short-lived
codes and a separate preview-only encrypted signing secret.

## Verification and remaining acceptance

Local checks pass: seven shared-card tests, fifteen web/OAuth/image safety tests,
SQL save/retry/isolation/history tests, TypeScript and optimized Next.js build.
Full historical PostgreSQL migrations preserve a synthetic pre-rebuild entry.
Browser screenshots use clearly labelled synthetic fixtures, not real account
acceptance. GitHub verification includes the historical gateway REST suite.

Real ChatGPT connection, one real trade and original uploaded-image transfer remain
user acceptance checks. The image-transfer gate stays off until that evidence is
returned. Production rollout and merging this feature branch require separate OK.

## Deployment checkpoint — 4 December 2026

GitHub push verification passed for code commit 221c5ce. A preview was requested in
separate Vercel project tjournal-slice-dev (prj_C19ixoGvZmOIFOttjvszuogDTmu9), but
Vercel returned target=production. Deployment dpl_8DQwo84tibbFupvuN1RB1TxQKgHG
was cancelled and confirmed CANCELED. Its URL is not a working preview.
Automatic approval review rejected the documented omit-target preview retry because
this project had returned production and an unapproved release remained possible.
At that checkpoint no further deployment was attempted. The user subsequently
provided the project-specific approval below, resolving this blocker. This does not authorise a live
Trading Journal Tools app update or production journal release.

Production journal counts and content hashes after all three development migrations
match the pre-migration baseline for entries, strategies, analyses and attachments.

## Approved deployment and HTTPS checks — 4 December 2026

The user approved only tjournal-slice-dev, even if Vercel labelled its first
deployment production. Free-plan/default build settings only, no paid add-ons
or custom domain. Existing encrypted variables were scoped to this project's
preview and production labels without retrieving the signing secret. Image
transfer was explicitly kept false. No production journal/Auth/app changes.

Deployment dpl_4rMhH35sezV7qc5Hp3coLThBPAb8 is READY; Vercel target is null
(preview), source 4608e7fddf5d7d6d833a64b62b2d3c1911ac7188, Next.js.
Build ran with default 2 cores/8 GB and completed in approximately 24 seconds.
The guide/checklist-only commit following deployment does not change deployed code.

Live HTTPS checks passed:

- Trades page: 200.
- MCP POST initialize without credentials: 401 with the exact protected-resource URL.
  Browser GET /mcp returns 405 because this is a POST-only MCP endpoint.
- OAuth resource and authorization-server discovery: 200, exact deployment issuer.
- Public-client registration: succeeds with an allowed ChatGPT HTTPS callback.
- OAuth authorize: 200 sign-in form, Secure/HttpOnly CSRF cookie, no credentials entered.
- Token endpoint: 400 for an invalid token request.
- Trades API: 401 without credentials.

No real ChatGPT OAuth completion or real trade is claimed by these checks.
Follow the seven steps above and send the saved-trade result or exact error.
Both temporary resources have pending teardown tasks in rebuild-checklist.md;
they remain available for acceptance and are not shut down by this handoff.
