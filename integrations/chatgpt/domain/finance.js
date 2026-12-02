import { dec, positive, sum, known } from './decimal.js';

export function plannedRisk({ direction, entry, stop, target, quantity, multiplier, fx_rate }) {
  const sign = direction === 'long' ? '1' : direction === 'short' ? '-1' : null;
  if (!sign) throw new Error('Direction must be long or short');
  const e = positive(entry, 'entry'), s = positive(stop, 'stop');
  const distance = e.sub(s).mul(sign);
  if (distance.cmp('0') <= 0) throw new Error('Initial stop is on the wrong side of entry or risk is zero');
  const reward = known(target) ? positive(target, 'target').sub(e).mul(sign) : null;
  if (reward && reward.cmp('0') <= 0) throw new Error('Target is on the wrong side of entry');
  return {
    initial_risk_distance: distance.toString(),
    reward_distance: reward?.toString() ?? null,
    planned_rrr: reward?.div(distance).toString() ?? null,
    monetary_risk: [quantity, multiplier, fx_rate].every(known) ? distance.mul(positive(quantity)).mul(positive(multiplier)).mul(positive(fx_rate)).toString() : null,
  };
}
export function positionSize({ monetary_risk, direction, entry, stop, multiplier, fx_rate, quantity_step }) {
  const distance = dec(plannedRisk({ direction, entry, stop }).initial_risk_distance);
  const unitRisk = distance.mul(positive(multiplier, 'contract multiplier')).mul(positive(fx_rate, 'FX conversion'));
  const raw = positive(monetary_risk, 'monetary risk').div(unitRisk);
  let quantity = raw;
  if (known(quantity_step)) {
    const step = positive(quantity_step, 'quantity step');
    quantity = dec((raw.value / step.value).toString()).mul(step);
  }
  return { quantity: quantity.toString(), actual_monetary_risk: quantity.mul(unitRisk).toString(), unused_risk: dec(monetary_risk).sub(quantity.mul(unitRisk)).toString() };
}
export function tradeMetrics(position, instrument = {}, account = {}) {
  const warnings = [], conflicts = [];
  for(const key of ['actual_entry_price','initial_quantity','initial_stop','initial_target','initial_monetary_risk','fx_rate','contract_multiplier'])if(known(position[key]))positive(position[key],key);
  const sign = position.direction === 'long' ? '1' : position.direction === 'short' ? '-1' : null;
  const fills = position.fills || [];
  let inventory = dec('0'), cost = dec('0'), realisedQuote = dec('0');
  let lastTime = null;
  for (const fill of fills) {
    const qty = positive(fill.quantity), price = positive(fill.price);
    if (!fill.time || !Number.isFinite(Date.parse(fill.time))) throw new Error('Fills need an actual timestamp');
    if (lastTime !== null && Date.parse(fill.time) < lastTime) throw new Error('Fills must be in execution order; use an explicit correction');
    lastTime = Date.parse(fill.time);
    if (fill.kind === 'entry') { inventory = inventory.add(qty); cost = cost.add(qty.mul(price)); }
    else if (fill.kind === 'exit') {
      if (!sign || qty.cmp(inventory) > 0) throw new Error('Exit exceeds the confirmed open quantity');
      const average = cost.div(inventory);
      realisedQuote = realisedQuote.add(price.sub(average).mul(sign).mul(qty));
      inventory = inventory.sub(qty); cost = inventory.cmp('0') === 0 ? dec('0') : cost.sub(average.mul(qty));
    } else throw new Error('Unknown fill kind');
  }
  const entries = fills.filter(f => f.kind === 'entry'), exits = fills.filter(f => f.kind === 'exit');
  const entryQty = sum(entries.map(f => f.quantity)), exitQty = sum(exits.map(f => f.quantity));
  const averageEntry = entries.length ? sum(entries.map(f => dec(f.price).mul(f.quantity))).div(entryQty) : null;
  const averageExit = exits.length ? sum(exits.map(f => dec(f.price).mul(f.quantity))).div(exitQty) : null;
  const currency = position.currency || account.currency || null;
  if(position.currency&&account.currency&&position.currency!==account.currency)conflicts.push('Position currency conflicts with its linked account currency');
  if(position.symbol&&instrument.symbol&&position.symbol!==instrument.symbol&&!(instrument.aliases||[]).includes(position.symbol))conflicts.push('Position instrument conflicts with its registered broker specification');
  const multiplier = instrument.contract_multiplier ?? position.contract_multiplier ?? null;
  const quote = instrument.quote_currency || position.quote_currency;
  const fx = known(position.fx_rate) ? position.fx_rate : quote && currency && quote === currency ? '1' : null;
  const closed = ['closed','reviewed'].includes(position.status) && position.close_confirmed === true;
  if(closed&&known(position.initial_quantity)&&entries.length&&entryQty.cmp(position.initial_quantity)!==0)conflicts.push('Confirmed initial quantity conflicts with the complete entry fill history');
  if (closed && entries.length && inventory.cmp('0') !== 0 && !position.close_fill_pending) conflicts.push('Closed trade still has unmatched entry quantity');
  const reconciled=entries.length>0&&exits.length>0&&inventory.cmp('0')===0;
  if(closed&&!reconciled)warnings.push('Closure is confirmed but the complete exit fill history is still pending');
  const hasPath = entries.length > 0 && exits.length > 0;
  const gross = sign && hasPath && known(multiplier) && known(fx) ? realisedQuote.mul(positive(multiplier)).mul(positive(fx)) : null;
  const feesKnown = fills.length > 0 && fills.every(f => known(f.fee));
  if (fills.some(f => known(f.fee) && dec(f.fee).cmp('0') < 0)) throw new Error('Costs must be non-negative');
  if (known(position.financing_cost) && dec(position.financing_cost).cmp('0') < 0) throw new Error('Financing cost must be non-negative');
  const fees = feesKnown ? sum(fills.map(f => f.fee)) : null;
  const calculatedNet = closed && reconciled && gross && fees && known(position.financing_cost) && !conflicts.length ? gross.sub(fees).sub(position.financing_cost) : null;
  const reportedNet = closed && position.net_pnl_confirmed === true && position.costs_included === true && known(position.reported_net_pnl) ? dec(position.reported_net_pnl) : null;
  if (calculatedNet && reportedNet && calculatedNet.sub(reportedNet).abs().cmp('0.000000001') > 0) conflicts.push('Reported net P&L conflicts with fills and costs');
  const net = !conflicts.length ? reportedNet || calculatedNet : null;
  let risk = known(position.initial_monetary_risk) ? positive(position.initial_monetary_risk, 'initial monetary risk') : null;
  let priceR = null, planned = null;
  if (sign && averageEntry && known(position.initial_stop)) {
    try {
      planned = plannedRisk({ direction: position.direction, entry: averageEntry.toString(), stop: position.initial_stop, target: position.initial_target });
      if (!risk && known(multiplier) && known(fx)) risk = dec(planned.initial_risk_distance).mul(entryQty).mul(multiplier).mul(fx);
      if (closed && reconciled && averageExit) priceR = averageExit.sub(averageEntry).mul(sign).div(planned.initial_risk_distance);
    } catch (error) { conflicts.push(error.message); }
  }
  if (!feesKnown) warnings.push('Fees are unknown; unknown costs were not treated as zero');
  if (!known(position.financing_cost)) warnings.push('Financing cost is unknown');
  if (!known(multiplier)) warnings.push('Broker contract multiplier is unknown');
  if (!known(fx)) warnings.push('Quote-to-account FX conversion is unknown');
  if (!risk) warnings.push('Initial monetary risk is unknown; monetary R is unavailable');
  const actual = position.mode === 'actual_executed';
  const eligible = actual && closed && position.execution_confirmed === true && currency !== null && net !== null && !conflicts.length;
  const firstEntry = entries[0]?.time ?? position.actual_entry_time ?? null;
  const lastExit = exits.at(-1)?.time ?? position.actual_exit_time ?? null;
  return {
    average_entry: averageEntry?.toString() ?? null, average_exit: averageExit?.toString() ?? null,
    entry_quantity: entries.length ? entryQty.toString() : null, exit_quantity: exits.length ? exitQty.toString() : null,
    open_quantity: entries.length && !(closed&&!reconciled) ? inventory.toString() : null,
    unreconciled_fill_quantity:closed&&!reconciled?inventory.toString():null,
    gross_realised_pnl:(!closed||reconciled)?gross?.toString()??null:null,
    known_fill_realised_pnl:gross?.toString()??null,fees: fees?.toString() ?? null,
    net_realised_pnl: conflicts.length ? null : net?.toString() ?? null, currency,
    initial_monetary_risk: risk?.toString() ?? null,
    realised_r: !conflicts.length && net && risk ? net.div(risk).toString() : null,
    user_reported_r: position.user_reported_r ?? null,
    price_based_r_estimate: priceR?.toString() ?? null,
    planned_rrr: planned?.planned_rrr ?? null,
    holding_seconds: firstEntry && lastExit ? (Date.parse(lastExit) - Date.parse(firstEntry)) / 1000 : null,
    verified_performance_eligible: eligible, warnings, conflicts,
    simulated_performance_eligible:['paper_trading','replay','backtest'].includes(position.mode)&&closed&&position.execution_confirmed===true&&currency!==null&&net!==null&&!conflicts.length,
    calculation_basis: reportedNet ? 'user_confirmed_net_after_costs' : calculatedNet ? 'weighted_average_fills_and_known_costs' : 'insufficient_facts',
    decimal_precision: 12,
    comparison_rounding_tolerance:'0.000000001',
  };
}

export function performance(records, groupBy = ['currency','mode'], mode='actual_executed') {
  const buckets = new Map();
  for (const record of records) {
    if (record.mode!==mode||!(mode==='actual_executed'?record.metrics?.verified_performance_eligible:record.metrics?.simulated_performance_eligible)) continue;
    const dimensions = [...new Set(['currency','mode', ...groupBy])];
    const key = Object.fromEntries(dimensions.map(k => [k, record[k] ?? record.metrics[k] ?? 'unknown']));
    const encoded = JSON.stringify(key);
    if (!buckets.has(encoded)) buckets.set(encoded, { dimensions: key, rows: [] });
    buckets.get(encoded).rows.push(record);
  }
  return [...buckets.values()].map(({ dimensions, rows }) => {
    const pnl = rows.map(r => dec(r.metrics.net_realised_pnl));
    const wins = pnl.filter(v => v.cmp('0') > 0), losses = pnl.filter(v => v.cmp('0') < 0);
    const gp = sum(wins), gl = sum(losses).abs();
    const rs = rows.filter(r => known(r.metrics.realised_r)).map(r => dec(r.metrics.realised_r)).sort((a,b) => a.cmp(b));
    const timed = rows.every(r => r.exit_time && Number.isFinite(Date.parse(r.exit_time)));
    let equity = dec('0'), peak = dec('0'), maxDD = dec('0'), streak = 0, maxStreak = 0;
    const curve = [];
    if (timed) for (const r of [...rows].sort((a,b) => Date.parse(a.exit_time) - Date.parse(b.exit_time) || String(a.id).localeCompare(String(b.id)))) {
      const v = dec(r.metrics.net_realised_pnl); equity = equity.add(v);
      if (equity.cmp(peak) > 0) peak = equity;
      const dd = equity.sub(peak); if (dd.cmp(maxDD) < 0) maxDD = dd;
      streak = v.cmp('0') < 0 ? streak + 1 : 0; maxStreak = Math.max(streak, maxStreak);
      curve.push({ time: r.exit_time, cumulative_pnl: equity.toString(), drawdown: dd.toString() });
    }
    return { ...dimensions, trades: rows.length, wins: wins.length, losses: losses.length, breakeven: rows.length - wins.length - losses.length,
      win_rate_pct: dec(wins.length).div(rows.length).mul('100').toString(), net_pnl: sum(pnl).toString(),
      expectancy: sum(pnl).div(rows.length).toString(), profit_factor: gl.cmp('0') > 0 ? gp.div(gl).toString() : null,
      profit_factor_reason: gl.cmp('0') === 0 ? 'No observed losses; profit factor is undefined' : null,
      average_winner: wins.length ? gp.div(wins.length).toString() : null,
      average_loser: losses.length ? sum(losses).div(losses.length).toString() : null,
      mean_realised_r: rs.length ? sum(rs).div(rs.length).toString() : null,
      median_realised_r: rs.length ? (rs.length % 2 ? rs[Math.floor(rs.length/2)] : rs[rs.length/2-1].add(rs[rs.length/2]).div('2')).toString() : null,
      total_r: rs.length ? sum(rs).toString() : null, r_coverage: rs.length,
      max_realised_balance_drawdown: timed ? maxDD.toString() : null, max_consecutive_losses: timed ? maxStreak : null,
      equity_curve: timed ? curve : null, drawdown_basis: 'closed_trade_cumulative_pnl; excludes floating equity',
      small_sample: rows.length < 30, sample_warning: rows.length < 30 ? 'Small sample; no claim of a validated edge' : null,
    };
  });
}
