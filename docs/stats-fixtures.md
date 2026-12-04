# Dashboard arithmetic and eligibility

The server reuses the existing fixed-decimal and planned-risk engine. The web only
formats returned values and positions chart marks; it never aggregates finance.
Every slice uses the same filter function for Trades, Dashboard and tj_get_stats.
Date filters use inclusive London entry dates; unknown dates fail an active range.

Independent closed fixture: R = [2, -1, 0, 1.5, -0.5], plus one unknown closed
trade, one active trade and one idea. The last -0.5 is user-reported because its
exit is unknown; all other measured results use prices, without P&L/quantity/fees.

| Measure | Hand calculation / expected |
| --- | --- |
| Actual trades | 7 (6 closed + 1 active); idea excluded |
| R coverage | 5 of 6 closed: 4 price, 1 reported, 1 unknown |
| Total / average / expectancy | 2 R / 0.4 R / 0.4 R |
| Win rate | 2 winners / 5 measured = 40%; zero is measured breakeven |
| Profit factor in R | 3.5 / 1.5 = 7/3, truncated to 12 decimal places |
| Equity | 2, 1, 1, 2.5, 2 R |
| Maximum drawdown | 1 R |
| Group A: [2, -1] | 50% win rate, 0.5 R expectancy |
| Known gross P&L / costs | (100 - 5) + (-50 - 2) = 43 USD; a third P&L without costs excluded |
| Tagged plan adherence | 2 of 3 tagged = 66.666…%; untagged not inferred |
| Latest unknown result | Breaks the known streak; never skipped to claim a current streak |
| Rolling 20 | No points below 20 measured trades; exactly 20 yields one point |

Price R uses actual entry, initial stop, direction and actual exit. A moved stop
never changes initial risk. Partial exits need complete original-position fractions
adding to one and every actual exit price. Only explicitly reported R can fill a
missing price result. No planned target R, guessed fill, unknown outcome or idea
becomes a realised result. Unknown R stays excluded from R KPIs and all R charts.

Drawdown is absolute peak-to-trough decline of closed-trade cumulative R, not
floating equity. Actual close timestamps order it; undated closes appear last in
stable case-ID order with a visible warning. Weekday uses London entry day;
monthly summary uses London close month, with an explicit Unknown month group.

PnL fields mean gross realised P&L before separately supplied costs. Money requires
both and a currency; currencies are never combined. Reported money is separate
from price R. Tag results show associations, not causation, and tags may overlap.
Small-sample warnings apply below 20 measured trades, including breakdown rows.

Executable assertions: integrations/tj-slice/analytics.test.mjs and filters.test.mjs.
