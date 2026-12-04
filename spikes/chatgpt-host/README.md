# Development-only ChatGPT host spike

This is the explicitly requested minimal MCP diagnostic, not a product tool or a
production deployment. It imports no journal modules, reads no secrets, connects
to no database and cannot save entries. It exposes one read-only diagnostic tool
with show/callback/image_probe modes and one text/html+skybridge resource.

```bash
node --test spikes/chatgpt-host/server.test.mjs
node spikes/chatgpt-host/server.mjs
```

The default dev port is 3000; set PORT to change it. GET / is a standalone preview.
POST /mcp supports initialization/discovery, tools/list/call, resources/list/read
and ping. The local server is deliberately absent from every production build and
the production Site manifest. Do not install it over the existing private app.

## What counts as proof

In the **real ChatGPT host**, a compatible development connection must load the
resource, render its actual button and return the same fresh nonce from the real
server callback through window.openai.callTool. Capture both the rendered UI and
matching receipt. Neither this preview nor the tests' mocked transport is proof.

For an original image, attach an explicitly authorised test image in ChatGPT and
compare its original checksum/size to the image_probe receipt. The descriptor uses
openai/fileParams with a top-level image object declaring download_url, file_id,
mime_type and file_name. The latter two are optional. The probe accepts only HTTPS
OpenAI file-host URLs, refuses redirects and downloads at most 5 MiB. It returns a
checksum/size, never raw bytes or the temporary URL. A downloaded file without an
original checksum is explicitly not declared original-byte verified.

Current documentation describes MCP Apps with standard UI metadata and describes
openai/outputTemplate, widgetAccessible and window.openai.callTool as compatibility
paths. This spike intentionally exercises the requested skybridge path rather than
silently replacing the acceptance criterion with a standalone webpage.

## Current result

The available real ChatGPT browser is signed out. No development connector was
installed, no chat was sent, and no original chart was attached. The local probe
correctly disables its button outside the host. Seven local protocol/security tests
pass; the host round trip and actual chat-image transfer remain unverified.

See ../../docs/host-spike.md for screenshots, exact results and the typed-send
fallback. Finishing host verification requires a signed-in test session, explicit
authorisation for the isolated development connection, and a test image supplied
through that chat. Do not weaken the production bridge to work around this.

## Temporary public user test (separate Site)

The requested public test is now available at
https://tjournal-host-test-20261204.saanyan002.chatgpt.site . Use `/test-mcp` for a
no-auth custom connector and `/test-image.png` for the exact committed diagnostic
image. The current account setup and copy/paste prompts are in
`../../docs/host-test-guide.md`.

This uses the portable probe.mjs engine and the separately bundled worker.mjs;
the Node development server still works for local tests. `npm ci && npm run build`
inside this directory builds the disposable Worker, using its own separate
.openai/hosting.json. It has no production journal project identity or bindings.

Public HTTPS initialization, tool/resource discovery, nonce callback and exact
image download were verified. The actual ChatGPT widget and a user-uploaded
original image are **still awaiting the user's real-host test**. Keep the Site up
until results arrive, then record pass/fail and unpublish this development Site
only. The production journal app is not changed.
