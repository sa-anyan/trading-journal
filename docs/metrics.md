# Metrics, provenance and strategy schema

All figures are produced by the database (`journal_private.trade_metrics`,
`tool_get_performance`, `prop_progress`, `run_ladder`, `run_hypothetical`).
The Research Lab's resampling (bootstrap, Monte Carlo, risk of ruin) is the
only calculation done in the app, and it only resamples realised R values the
database produced.

## Per trade

| Metric | Definition | Unknown when |
| --- | --- | --- |
| Average entry / exit | Quantity-weighted mean of fill / exit prices (events, with corrections overlaid) | Any fill price is unknown |
| Initial risk distance | `sign × (avg entry − initial stop)`; long sign +1, short −1 | Entry or initial stop unknown; a stop on the wrong side is a **conflict**, not a number |
| Initial R:R | `sign × (initial target − avg entry) / initial risk distance` | Target unknown |
| Net realised P&L | Sum of P&L on close and partial-close events. Calculated by the journal only when quote currency = P&L currency and fees are known; otherwise the user's or broker's figure | Any exit lacks P&L |
| P&L source | The weakest provenance among the exits (`calculated` < `user_confirmed` etc.) | — |
| Realised R | `net realised P&L / initial monetary risk`, same currency only | Risk or P&L unknown, or currencies differ (never converted) |
| Price-based R estimate | `sign × (avg exit − avg entry) / initial risk distance`. Labelled an estimate: it ignores costs and partial sizing | Exit price unknown |
| Reported R | What the user said ("closed at 2R"). Stored as `user_reported`; never treated as realised R. A mismatch with realised R is a conflict | — |
| Breakeven stop | `breakeven="price"` sets the stop to the actual average entry; `"cost_adjusted"` adds the user's stated cost per unit. The initial stop is never changed | Entry unknown |

## Aggregates (`get_performance`)

Groups are always split by currency; amounts in different currencies are never
added. By default only **verified** trades are counted.

| Metric | Definition |
| --- | --- |
| Win / loss / breakeven | Net realised P&L > 0 / < 0 / = 0 |
| Win rate | wins / trades, with a 95% Wilson score interval |
| Expectancy per trade | Mean net realised P&L (group currency) |
| Average win / loss, payoff ratio | Means of winners and losers; payoff = avg win / |avg loss| |
| Profit factor | Gross profit / |gross loss|. **Undefined** (null, with a note) when there are no losses |
| Average / median / total R | Over trades with realised R; `r_coverage` says how many |
| R standard error | Sample standard deviation / √n |
| Max drawdown | Largest peak-to-trough fall of cumulative closed-trade P&L from a zero baseline (realised, not equity) |
| Max consecutive wins / losses | From the closed-time ordered sequence |
| Holding time | Mean and median minutes from open to close |
| Sample warning | Under 30 trades: anecdotal. Under 100: still uncertain |

`data_coverage` reports trades excluded as unverified, missing P&L or missing
R, and open positions (never included).

Grouping dimensions: strategy version or family, symbol, asset class, account,
direction, session (UTC buckets: Asia 00–07, London 07–12, New York 12–17,
late 17–24), weekday, month, year, setup class, execution / setup / trendline
timeframe, stop method, ATR buffer, planned target R, trading mode, adherence,
P&L source.

## Verified statistics

A trade is verified when all hold: it is closed; execution was confirmed by the
user or a broker import; P&L is complete; P&L source is `user_confirmed`,
`broker_imported` or `calculated`; and its currency is known. v1 entries
migrated by the backfill are `user_reported` and therefore unverified until the
user confirms them with `correct_trade_fact`.

## Prop-firm progress

Computed from the latest account snapshot (values read from the platform), the
rule set the user confirmed, and journalled trades. Every rule reports its
`basis`. Trailing max loss uses the highest recorded snapshot, so intraday
peaks between snapshots are unknown. Daily loss uses the first snapshot of the
reset day. Objectives are never marked as passed: the platform is the authority.

## Research

- **Hypothetical expectancy** uses assumed win rates and payoffs:
  `E = p·reward − (1−p)·loss − cost`, breakeven win rate `(loss + cost)/(reward + loss)`.
  Results are labelled HYPOTHETICAL and never mixed with measured results.
- **Target and ATR-buffer ladders** replay stored candles from each real entry.
  The entry candle's remainder is not replayed; a candle that hits stop and
  target is counted as a loss (intrabar order unknown); ATR is the simple mean
  true range of the N completed candles before entry; a gap of more than three bars stops
  the walk as a data gap (excluded, not counted as either outcome).
- **MAE / MFE** use the highest high and lowest low of candles overlapping the
  holding period (an upper bound at that resolution). Screenshots are never used.
- **Resampling** (Research Lab) assumes independent trades and that the future
  resembles the sample. Risk of ruin uses a static drawdown from the starting balance.

## Provenance values

| Value | Meaning | Allowed for actual fills |
| --- | --- | --- |
| `user_confirmed` | The user stated or confirmed the exact value | yes |
| `broker_imported` | From a broker statement or import | yes |
| `screenshot_visible` | Read from an image | only with a broker/position screenshot as evidence |
| `user_reported` | Approximate or casual statement | yes, but not verified |
| `calculated` | Derived by the journal | yes |
| `estimated`, `strategy_default`, `ai_inferred` | Not observed | **no** |
| `unknown` | Source not known | — |

## Strategy rules schema

```json
{
  "timeframes": {"context": ["1d","4h"], "structure": ["1h"], "setup": ["1h","15m"], "execution": ["3m"], "confirmation": ["5m","1m"]},
  "instruments": ["EURUSD"], "sessions": ["london"], "setup_classes": ["breakout_retest"],
  "defaults": {"target_r": 2, "stop_method": "structural_invalidation", "risk_per_trade_pct": 1,
               "atr": {"timeframe": "15m", "period": 14, "multiplier": 0.5, "mode": "current"},
               "partial_exits": [{"at_r": 1, "fraction": 0.5}], "breakeven": "after 1R", "max_trades_per_day": 3},
  "rules": [{"id": "fixed_target", "category": "target", "text": "Fixed 2R", "required": true,
             "kind": "quantitative", "definition_status": "agreed"}],
  "checklist": ["..."], "research_hypotheses": ["..."]
}
```

Rule categories: context, filter, setup, entry, confirmation, stop, target,
risk, management, exit, exclusion, session. Discretionary rules stay
`ambiguous` until the user defines them; ambiguous rules block locking unless
the user accepts them explicitly. Locked versions are immutable; changes create
a new draft version (`based_on_version_id`).
