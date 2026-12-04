# ChatGPT compatibility spike — 4 December 2026

**Plain-English result:** the diagnostic is ready, but the available ChatGPT test
browser is signed out. I could not prove that a card button works in your signed-in
ChatGPT account. There was also no user-uploaded image in this request to check.
This is an access/input blocker, not evidence that ChatGPT cannot support widgets
or authorised image transfer.

The spike was stopped early after confirming the access boundary, within its
half-working-day maximum. No paid provider, production deployment, app replacement,
Auth change, journal write or new database structure was introduced.

## Evidence

![Actual ChatGPT access screen: signed out](evidence/host-spike/chatgpt-access.png)

The screenshot above is an actual fresh headless browser capture of
https://chatgpt.com/. A separate browser access check also observed Log in and Sign
up for free. Neither inspected unrelated conversations or entered credentials.
The screenshot is not a widget test and not a screenshot of the user's own session.
The captured page text/URL/title are recorded in evidence/host-spike/capture.json.

![Local diagnostic: host callback disabled outside ChatGPT](evidence/host-spike/local-widget-no-host.png)

The local screenshot shows the actual development page. Its button is disabled
because window.openai.callTool is absent. There is no injected fake bridge. This
proves graceful capability detection only, not host rendering/callback success.

## Requested checks

| Check | Evidence obtained | Outcome |
| --- | --- | --- |
| Minimal MCP tool and text/html+skybridge resource | One isolated diagnostic tool, resource metadata and seven passing tests | Local protocol contract tested |
| Button calls window.openai.callTool | Real callback code, nonce receipt checks, standalone button disabled | **Real ChatGPT round trip unverified**: no signed-in test session/development connection |
| Image uploaded in chat reaches the tool as original bytes | Current documented file-parameter schema and a bounded checksum probe; mocked-byte unit test | **Actual user-chat transfer unverified**: no test image or connected development host |
| No production/data changes | Spike has no database/secret/product imports and is not in a deployment build | Production untouched |

A literal image is not automatically included in arbitrary MCP arguments. Current
OpenAI documentation provides explicit openai/fileParams file descriptors containing
an authorised temporary download_url and file_id, plus optional MIME/name. Widget
uploadFile/selectFiles/getFileDownloadUrl are also documented, with host/capability
limits. Those are test candidates, not proof they work in this account. No temporary
file URL is treated as permanent evidence or fetched without the bounded allowlist.

Sources checked during this spike:

- https://developers.openai.com/apps-sdk/build/chatgpt-ui
- https://developers.openai.com/apps-sdk/reference/
- https://github.com/openai/mcp-extensions/blob/main/docs/spec.md

Current docs recommend standard MCP Apps metadata/bridge and retain OpenAI-specific
compatibility aliases. The requested legacy skybridge MIME and callback still need
an actual host acceptance check; documentation is not a substitute for that check.

## Default fallback for the first vertical slice

Proceed with an **unsaved markdown draft card** and explicit typed **send to TJ**.
Show Idea/Active/Closed, taxonomy, known levels/Needs levels, R basis, verbatim user
notes, separate short user/AI notes and image status. Correcting the card regenerates
the read-only draft. Only tj_send_entry after the explicit confirmation writes the
record. Repeated sends use the same request ID.

If original bytes cannot be transferred, the confirmed send returns the same saved
case's private upload URL and clearly says **image not stored — tap to upload**.
Do not create an unrelated case, save a draft merely to obtain an upload link or
claim the screenshot is stored. This fallback preserves the existing private upload
implementation and does not add a public upload surface.

## Finishing the real-host check

A signed-in ChatGPT test session must authorise the isolated development MCP
connection (not a production app update). Then invoke the diagnostic, click the
button and capture the matching server nonce. Attach a user-approved test image and
compare its original hash/size with the receipt. No real trade needs to be saved to
do these diagnostics. A live production tool update remains subject to explicit OK.

The current development preview is personal and temporary, not a published product:
http://127.0.0.1:49436/ . It cannot load a host bridge outside ChatGPT. The configured
owner-only cloud preview is also available while the development server runs.

## Tests

- Seven new Node tests passed: resource/metadata, callback contract, missing image,
  checksum handling, untrusted-URL rejection and invalid operations.
- Real local-browser assertion passed: callback button disabled without host bridge.
- Existing CI is run by the phase PR; its actual result is checked separately.
- No real-host widget pass, original-chat-image pass or production deployment is
  claimed. The prior production base64-storage test proves a different upload path.

## Public user-run test ready — 4 December 2026

The isolated, secret-free diagnostic is now publicly available. Follow
[the numbered host-test guide](host-test-guide.md), including its exact synthetic
PNG download, SHA-256 and receipt/screenshot requirements. Use /test-mcp rather
than the platform-reserved /mcp path. Public HTTPS tool/resource/callback smoke
checks pass; these are not a real ChatGPT widget or original-image pass.

User evidence is pending. Keep this diagnostic online until the user returns it,
then record pass/fail here and close only this temporary test Site. The slice uses
the approved typed-send fallback meanwhile. The older localhost link above is
historical and is not the user test URL.
