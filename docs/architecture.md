# Architecture and accounting

```mermaid
flowchart LR
    U[User and ChatGPT] -->|MCP tools| S[Private Sites Worker]
    U -->|Authorised file fallback| S
    S -->|Trusted identity and bridge secret| E[Supabase Edge gateway]
    D[Streamlit dashboard] -->|Verified user JWT| E
    D -->|User JWT and RLS reads| P[(PostgreSQL)]
    E -->|Owner scoped queries and atomic RPCs| P
    E --> O[(Private original image storage)]
    E --> C[Deterministic domain engine]
    L[Historical import tools] --> A[(Legacy archive)]
    D -->|Explicit legacy owner only| A
    C -.-> M[Market data provider: unconfigured]
```

## Reconciliation

Main was the legacy Streamlit app. PR #3 proposed an email-keyed event store and
binary image table that had not been deployed. PR #4 supplied the deployed UUID
owned journal, Storage and private MCP gateway. This rebuild extends PR #4's
canonical schema and incorporates append-only, completeness and schematic concepts
without creating PR #3's competing tables. Neither old PR is auto-merged or closed.
Historical tables and source records remain available.

## Data model

| Record | Meaning |
| --- | --- |
| journal_entries | Canonical case metadata and current event-derived case_state projection |
| journal_case_events | Immutable observations, plans, executions, fills, modifications, corrections, reviews, behaviour, lessons and mentorship |
| journal_strategies / journal_strategy_events | Original explanations, structured versions, draft/lock state and immutable commands |
| journal_analyses | Immutable chart observations, schematics and research inputs/results |
| journal_attachments | Private original metadata, checksum, evidence role, capture time and related event |
| journal_attachment_attempts | Append-only pending/stored/failed recovery ledger |
| journal_accounts / journal_account_snapshots | Identity, currency, configured rules and immutable timestamped aggregate observations |
| journal_instruments | Broker-specific, effective-dated contract/tick/pip specifications and aliases |
| journal_preferences | Owner timezone, session and currency settings; editing UI pending |
| journal_chatgpt_links / journal_gateway_config / journal_gateway_rate_limits | Private identity bridge, credential digest and rate control |
| strategies / strategy_versions / sessions / trades | Preserved legacy archive, distinct from verified chat executions |

Existing entries receive immutable legacy_snapshot events. Old drawing prices and
reported results are not silently promoted into actual executions. Legacy metadata
updates retain before/after audit events. Events, analyses, strategy commands,
account snapshots and upload attempts are append-only. Locked rules need a new
version. Explicit corrections preserve original facts and reasoning.

The event RPC locks the case row, validates owner, request ID and expected revision,
then commits event and projection atomically. Position IDs distinguish multiple
executions. Execution freezes the strategy/account/instrument/plan context so
relabelling a case cannot rewrite historical performance. Search covers notes,
projection and analyses.

## Accounting

- Money/price arithmetic uses 12-decimal fixed-point BigInt with decimal strings.
  Statistical estimators and chart rendering use floating point separately. Excess
  precision and non-finite accounting inputs are rejected.
- Initial risk is signed entry minus initial stop; planned RRR divides signed
  target distance by initial risk. Long/short stops and targets must be valid.
  Moving a stop never changes the original risk denominator.
- Chronological fills use a weighted-average inventory ledger. Partial exits realise
  only exited quantity. Monetary P&L needs broker multiplier and quote-to-account
  FX; FX is 1 only when explicitly equal currencies establish it.
- Net P&L requires reconciled fills and known fees/financing, or an explicitly
  confirmed net-after-costs result. Missing costs are never zero-filled. Conflicting
  results are excluded. Closure can be saved with exit reconciliation pending;
  no exit price is inferred from a target or reported R.
- Monetary R is net P&L / initial monetary risk. Reported R and price-based R remain
  separate. Numerical reconciliation tolerance is 0.000000001, not an assumed
  currency tick or broker rounding convention.
- Verified performance includes explicitly confirmed closed actual positions with
  supported net P&L, currency and no conflict. Paper/replay/backtest require separate
  selection. Plans, observations and snapshots never enter actual trade totals.
  Currencies and trading modes are always separate groups.
- Profit factor is positive net results / absolute negative net results; without
  losses it is undefined. Unknown outcomes are not breakeven. R summaries disclose
  coverage. Small samples do not establish a validated edge.
- Realised balance drawdown starts at cumulative P&L zero, including an initial
  loss. Ordered drawdown/streaks need actual exit times; they exclude floating
  equity. Account snapshots remain a separate series.
- Sharpe/Sortino need at least 30 defined-frequency returns and explicit risk-free
  return. Annualisation is explicit. Zero variance/downside/drawdown yields an
  unavailable ratio. Bootstrap/IID Monte Carlo disclose their assumptions; ruin
  probability also requires an explicit threshold.

## Research

Hypothetical expectancy and opportunity frequency remain separate from empirical
results. Supplied licensed OHLC supports target/MAE/MFE simulations with unresolved
or explicit stop-first intrabar ambiguity. Bar extrema are bounds, not tick paths.
Wilder ATR uses only data available at decision time. No provider is connected:
screenshots cannot supply hidden history, exact intrabar order or unseen excursions.

The optional MTF trendline template is an unsaved research hypothesis. Rule checks
use agreed deterministic definitions and verified facts; discretionary prose and
AI-inferred observations remain unknown/not assessable. Prop monitoring uses
supplied versioned rules and timestamped snapshots; it never assumes a firm's
current policy or officially declares a pass. Balance changes need known external
cash flows before they can establish realised profit.

## Security

Sites supplies caller identity; Worker JSON cannot override it. Only the server
holds the bridge secret; PostgreSQL stores its digest. Edge also verifies Supabase
user JWTs through Auth and requires an existing journal link. Native subject/email
fields are ignored; native callers cannot relink another subject.

The Edge service role bypasses RLS, so handlers explicitly scope ownership and
composite foreign keys reject cross-owner links. Native Data API clients can read
owned canonical records but cannot bypass the membership gateway to mutate them.
Internal RPCs are service-role-only; gateway requests are limited to 120 per owner
per minute. No credentials are exported.

Storage is private with owner/case/content-hash paths and short-lived reads.
Original files cannot be overwritten. No permanent deletion or broker execution
tools exist. The Site stays owner-private; multiuser distribution needs a separate
access decision and testing.
