# T-Journal development ChatGPT setup

Stable connector: **https://tjournal-slice-dev.vercel.app/mcp**
Web journal: https://tjournal-slice-dev.vercel.app/

In ChatGPT Plugins choose + → Add custom MCP server (or the older Settings →
Apps → Advanced → Developer mode → Create flow). Name it T-Journal Development,
use the connector URL above, choose OAuth and sign in with the existing verified,
linked journal account. Enable it in a new chat. Do not edit Trading Journal Tools.
A phrase cannot install or connect an app. Some workspaces restrict custom apps.
Connection tokens expire within an hour; reconnect if prompted. The stable issuer
and unchanged encrypted signing secret preserve registrations across redeploys.

Create an optional ChatGPT Project named T-Journal. If your interface lets you
attach the development app to that Project, do so. Otherwise select it in each chat;
Project instructions alone cannot enable tools. Paste these Project instructions:

> This Project feeds my development T-Journal. Use only T-Journal Development for
> journal actions. On “This chat feeds into T-Journal”, call tj_start and list open
> trades that need an update. Preserve my original words verbatim, label AI notes,
> and ask only for missing facts that matter. Never invent prices, fills, times,
> outcome, confidence or P&L. Draft a card and show it before saving. Save only when
> I explicitly say “send to TJ” or click Send to TJ. Reuse that card's request ID.
> Updates attach to the existing case, preserving its original thesis and initial
> stop. Use tj_list_open to identify the trade; ask if ambiguous. Unknown outcomes
> stay unknown. Use tj_get_stats for statistics and include coverage/sample warnings.
> If tools are unavailable, explain how to enable this development connection.

## Tools and confirmation

Exactly seven tools are exposed: tj_start, tj_draft_entry, tj_send_entry,
tj_list_open, tj_draft_update, tj_send_update and tj_get_stats. Existing production
handlers are unchanged. The typed-send markdown card works now. Captures and
updates share signed owner-bound cards with a stable request ID; drafting/editing
never writes. A stale update revision requires a fresh review. Partial-close
fractions refer to the original position; a full close consumes its remainder.
Gross P&L and costs are separate optional facts. Unknown is never breakeven.

## Widget and image gates

TJ_WIDGET_HOST_VERIFIED=false and TJ_CHAT_IMAGE_TRANSFER_VERIFIED=false are set
only on the separate Vercel project. The widget exists in source but its metadata
and resources are hidden while the flag is false. Do not enable it until the
real-host callback passes. The image flag additionally requires the exact original
image checksum/size pass. See host-test-guide.md; local mocks do not prove either.

When enabled after host evidence, the widget renders the same card/markdown, offers
editable fields and re-drafts through the same tool, then calls the matching
confirmed-send tool with the same signed request ID. Dirty cards cannot be sent.
The host's file descriptors are used when available; otherwise receipts say the
image was not stored and provide the existing private upload path. No widget
scripts have journal credentials or direct database/network access.

## Acceptance and teardown

Use vertical-slice.md for the first real trade test. Review all three screens and
the labelled synthetic fixtures. The removal script is:

```sh
python scripts/tj_dev_fixtures.py delete --linked-account > /tmp/tj-remove-fixtures.sql
# Review and run this SQL through an authorised database-admin connection.
```

It targets only marked development fixtures/events and unused fixture strategies;
it never touches production tables. It requires exactly one linked account, or an
explicit owner UUID supplied locally. No account identifier is exported by the
single-account mode. Uploaded attachments on a fixture can block deletion; keep
real screenshots on real test cases. The user-run host test Site closes after its
evidence returns, and the Vercel project closes after slice acceptance, as tracked
in rebuild-checklist.md. No database deletion is part of site teardown.
