# Chat-first journal protocol

ChatGPT is the input surface; the journal is the durable read model. Never place broker orders. Never write private screenshots or account data to Git (this repository is public).

## Tool workflow
- Bare chart: create observation; identify symbol/timeframes, levels, directional alternatives, trigger, invalidation, uncertainty. Store original and separately labelled generated diagrams where attachment bytes are available.
- Watch or proposed trade: record setup, not execution. A TradingView position drawing alone is not execution.
- Explicit "executed": append execution event, preserve unknown fills/size as null; link to prior observation only when unambiguous.
- Modification: append event, never overwrite original stop/target.
- Explicit close: append close event; use reported actual P&L only, distinguish estimated price-based R from verified realised R.
- Outcome screenshot: append review, compare against immutable pre-event analysis; never rewrite prediction or mark hypothetical results as actual.
- FTMO dashboard: account snapshot, GBP currency, balance/equity distinct, observed time separate from capture time.
- Behavioural note: system loss vs execution loss vs unknown; tags include oversizing, distraction, external signal, early exit.
- Strategy experiment: record hypothesis and versions, not validated edge. 15M/1H trendlines, 3M execution, bounce/break-retest/failed-breakout, 2R/3R/5R, structural stop + pre-entry 15M ATR candidate.

## Ingestion
Append-only events with caller-generated UUID idempotency keys, optional parent case ID, observed time and server ingestion time, typed event kind, structured fields, original user text, AI analysis, uncertainty and tags. Attachments retain exact bytes and SHA-256; generated diagrams are separate assets. Do not claim an attachment saved unless returned receipt confirms it. Unknown values stay null. Never infer execution from a chart alone. Never count observations or research in realised trading statistics.

## Security and deployment
Keep existing authentication and database. The ingestion service must be separately deployed with a private authenticated tool connection; do not expose database credentials to ChatGPT. Private image bytes must be passed by the tool runtime, not reconstructed by the model from vision. If attachment transfer is unsupported, report that explicitly and accept metadata only or a manual upload. Do not fabricate links or claim integration is active before an end-to-end test.
