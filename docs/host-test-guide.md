# Test the T-Journal card in your ChatGPT account (about 10 minutes)

This is a **separate temporary, public development test**. It has no journal,
database connection, sign-in credentials or ability to save trades. It does not
replace or change your production Trading Journal Tools app.

- Test page: https://tjournal-host-test-20261204.saanyan002.chatgpt.site/
- Connector URL: **https://tjournal-host-test-20261204.saanyan002.chatgpt.site/test-mcp**
- Exact image download: https://tjournal-host-test-20261204.saanyan002.chatgpt.site/test-image.png
- Published checksum/size: https://tjournal-host-test-20261204.saanyan002.chatgpt.site/test-image.json

The `/test-mcp` endpoint is the same one-tool MCP diagnostic as `/mcp`; its distinct
path avoids the hosting platform's own reserved MCP connection flow. Use the exact
connector URL above for this no-auth test. Do not enter your Supabase or journal
password anywhere in this test.

## 1. Add the temporary connector

1. Open ChatGPT on the web and sign in to the account where you want T-Journal.
2. **Current ChatGPT:** open **Plugins**, click **+**, then **Add custom MCP server**.
   Current OpenAI instructions say Developer Mode is no longer required for this
   Plugins flow. You acknowledge the server's risk warning instead.
3. **If your account still has the older Apps interface:** open your profile →
   **Settings → Apps → Advanced settings**, enable **Developer mode** if that toggle
   is present, then choose **Create app/Create**. Some workspaces put creation under
   **Workspace settings → Apps → Create**. These labels depend on your account's
   interface; do not change workspace policy or buy a plan to complete this test.
4. Name it **T-Journal Host Test**. For the connection/server URL paste:
   `https://tjournal-host-test-20261204.saanyan002.chatgpt.site/test-mcp`.
5. Select **No authentication/None** for this read-only diagnostic. Review the risk
   warning, acknowledge it if you are comfortable, then choose **Create as a plugin**
   (or **Scan tools**, then **Create** in the older interface).
6. Confirm the discovered list contains **only `tj_spike`**. Install/enable the new
   temporary plugin if ChatGPT asks. Do not edit the existing Trading Journal Tools
   connection. If custom server creation is unavailable or blocked by policy, stop
   and send a screenshot of that message; this is an account limitation, not a
   failed card or file test.

Current official guidance:
https://developers.openai.com/apps-sdk/deploy/connect-chatgpt and
https://help.openai.com/en/articles/12584461-developer-mode-and-mcp-apps-in-chatgpt

## 2. Test the card and button

7. Start a **new chat**, type `@`, and select **T-Journal Host Test**. If your older
   interface uses the **+ / Apps** picker instead, enable the same temporary app there.
8. Paste this exact prompt:

   > Use only T-Journal Host Test. Call `tj_spike` with `action: "show"` and show its
   > returned card. Do not call its callback action yourself, do not simulate a
   > widget, and do not save anything. I will click the button myself.

9. A real card should show **Test host callback**. Click that button once. A pass
   shows **Matching server callback received: [a long ID]. No journal data was saved.**
   The same ID must come back from the server; merely seeing the card is not a pass.
10. Take a screenshot containing the card, its button and the result message. Copy
    the full displayed matching ID. If there is only text, the card never appears,
    the button is disabled, or there is an error, screenshot that instead. Report
    what actually happened; do not let ChatGPT claim it clicked for you.

Opening the test page in an ordinary browser will correctly show **Host bridge
unavailable**. That standalone page is not the in-chat card test.

## 3. Test original image transfer

11. Download **tj-host-test.png** using the exact image link at the top. Save the
    original file—do not screenshot it, copy/paste a preview or edit/re-save it.
    The same file is committed at `spikes/chatgpt-host/fixtures/tj-host-test.png`.

    - Size: **4,243 bytes**
    - SHA-256: **`6a530fb8828f6f38273508b8152507b9ee52c6a6f895240072b9c1271cdd2e60`**
    - Dimensions: 320 × 180; clearly labelled synthetic diagnostic, not a market chart.

12. Attach that saved PNG to the **same ChatGPT chat** using the upload button. Then
    paste this prompt:

    > Use only T-Journal Host Test. Call `tj_spike` with action `image_probe` and
    > expected_sha256 `6a530fb8828f6f38273508b8152507b9ee52c6a6f895240072b9c1271cdd2e60`.
    > Pass this attached original file through the tool's `image` file parameter
    > using ChatGPT's authorised file reference. Do not reconstruct or re-encode
    > the image, invent a download URL, fetch the public fixture instead, or use
    > made-up base64. If you cannot pass the file, say so and show the tool result.
    > Return the receipt's image_received, byte_count, sha256,
    > original_bytes_verified and journal_saved fields exactly.

13. A complete byte-transfer pass requires all of:

    ```json
    {
      "image_received": true,
      "byte_count": 4243,
      "sha256": "6a530fb8828f6f38273508b8152507b9ee52c6a6f895240072b9c1271cdd2e60",
      "original_bytes_verified": true,
      "journal_saved": false
    }
    ```

    A different size/hash means original bytes were not preserved. A missing file
    or inaccessible URL means the transfer path is not yet established. Do not
    count a description of the image, a local unit test or the public download as
    a successful chat-upload test.

## 4. Send back this evidence

14. Reply to the development conversation with:

    - **Card:** appeared yes/no; button clicked by you yes/no; displayed matching ID
      or exact error; screenshot showing the real in-chat card/result.
    - **Image:** paste the five receipt fields above (or exact failure); screenshot
      showing the uploaded diagnostic image and tool result.
    - ChatGPT interface used (web/desktop/mobile), approximate test time and whether
      you used the current Plugins path or older Developer Mode path.

    Do **not** send passwords, access tokens, temporary download URLs, file IDs or
    unrelated private chat content. If useful, redact account identity from screenshots.

After you send the results, I will record each host check as pass/fail in
`docs/host-spike.md` and take this temporary development Site down. Until then the
URL stays up for your test. No trade or screenshot is stored in your journal by
this diagnostic.

## Developer record and teardown

- Separate Site ID: `appgprj_6b12a481b3a481919b67101f1e4f23f6`.
- Separate Site source: `/workspace/sites/tjournal-host-test-20261204`.
- No D1/R2/database/secret bindings; one stateless read-only diagnostic.
- Cloudflare quick tunnel was attempted but unavailable from this environment;
  this explicitly authorised separate public development Site is the fallback.
- Teardown: after evidence is received, fetch this Site's current state and use
  the supported unpublish operation for **this ID only**, if available. If this
  connection still has no unpublish tool, set this test Site back to owner-only
  access and replace its diagnostic Worker with a closed/410 response; verify the
  anonymous connector is no longer usable. Record which shutdown path was used.
  Do not touch production
  Site `appgprj_6b0eb04da5dc81918306f9d2e97508d6`.

Public transport verification completed on 4 December 2026: HTTPS initialize,
one-tool discovery, skybridge resource read, matching callback receipt, explicit
missing-image result and exact 4,243-byte fixture download/checksum all passed.
The reserved `/mcp` path was also checked, but `/test-mcp` remains the guide's
explicit no-auth endpoint. These are endpoint checks, not results from your
ChatGPT account.

Saved Site version: `appgprj_6b12a481b3a481919b67101f1e4f23f6~appgver_9a4dfcf96d308191abf52c4a121e04dc`.
Deployment: `appgdep_6b12a540c4c08191b27fb935d0d40568` (succeeded).
Deployed source commit: `454e89c78bf97081b0ac813872637c9291b7dba3`.
