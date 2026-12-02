import { dec, positive, sum, known } from './decimal.js';
import { plannedRisk } from './finance.js';

export function hypotheticalComparison(scenarios) {
  return { basis: 'hypothetical_assumptions_not_measured_performance', scenarios: scenarios.map(s => {
    const probability = dec(s.win_rate);
    if (probability.cmp('0') < 0 || probability.cmp('1') > 0) throw new Error('Win rate must be between zero and one');
    const reward = positive(s.reward_r), loss = positive(s.loss_r ?? '1');
    const expectancy = probability.mul(reward).sub(dec('1').sub(probability).mul(loss));
    return { ...s, expectancy_r_per_trade: expectancy.toString(),
      assumed_r_per_period: known(s.trades_per_period) ? expectancy.mul(positive(s.trades_per_period)).toString() : null,
      break_even_win_rate: loss.div(reward.add(loss)).toString(),
      warning: 'Assumed hit rates and opportunity frequency are not historical evidence; costs and dependence may change the result' };
  }) };
}
function validateBars(bars) {
  if (!Array.isArray(bars) || !bars.length || bars.length > 20000) throw new Error('Provide 1–20000 authorised OHLC bars');
  let last = -Infinity;
  for (const b of bars) {
    const time = Date.parse(b.time);
    if (!Number.isFinite(time) || time <= last) throw new Error('Bars require strictly increasing, timezone-qualified close times');
    if (!/(Z|[+-]\d\d:\d\d)$/.test(b.time)) throw new Error('Candle timezone is required');
    last = time;
    const o=positive(b.open),h=positive(b.high),l=positive(b.low),c=positive(b.close);
    if (h.cmp(l)<0 || h.cmp(o)<0 || h.cmp(c)<0 || l.cmp(o)>0 || l.cmp(c)>0) throw new Error('Invalid OHLC ordering');
  }
}
export function evaluateTargets({ direction, entry, stop, targets, bars, source, ambiguity_policy = 'unresolved' }) {
  if (!source?.provider || !source?.instrument || !source?.timeframe || !source?.licensed_use_confirmed) throw new Error('A source, instrument, timeframe and authorised use are required');
  validateBars(bars);
  const distance = dec(plannedRisk({ direction, entry, stop }).initial_risk_distance);
  const sign = direction === 'long' ? '1' : '-1';
  const adverse = bars.map(b => direction === 'long' ? dec(entry).sub(b.low) : dec(b.high).sub(entry));
  const favorable = bars.map(b => direction === 'long' ? dec(b.high).sub(entry) : dec(entry).sub(b.low));
  const max = values => values.reduce((a,b) => a.cmp(b)>0?a:b,dec('0'));
  return { basis: 'simulation_on_supplied_ohlc_not_actual_execution', source,
    assumptions: ['barriers filled at their stated levels only when no gap ambiguity exists','no invented costs, slippage or subsequent price path','bar times represent candle close'],
    mae_price_upper_bound: max(adverse).toString(), mfe_price_upper_bound: max(favorable).toString(),
    mae_r_upper_bound: max(adverse).div(distance).toString(), mfe_r_upper_bound: max(favorable).div(distance).toString(),
    excursion_precision: 'OHLC bar extrema; entry/exit intrabar ordering may be unresolved',
    targets: targets.map(r => {
      const target = dec(entry).add(distance.mul(positive(r)).mul(sign));
      for (const bar of bars) {
        const stopHit = direction === 'long' ? dec(bar.low).cmp(stop)<=0 : dec(bar.high).cmp(stop)>=0;
        const targetHit = direction === 'long' ? dec(bar.high).cmp(target)>=0 : dec(bar.low).cmp(target)<=0;
        const gap = direction === 'long' ? dec(bar.open).cmp(stop)<0 || dec(bar.open).cmp(target)>0 : dec(bar.open).cmp(stop)>0 || dec(bar.open).cmp(target)<0;
        if (gap) return { target_r:r, outcome:'ambiguous_gap', simulated_r:null, bar_time:bar.time };
        if (stopHit && targetHit) return { target_r:r, outcome:'ambiguous_intrabar', simulated_r:ambiguity_policy==='stop_first'?'-1':null, ambiguity_policy, bar_time:bar.time };
        if (stopHit || targetHit) return { target_r:r, outcome:stopHit?'stop':'target', simulated_r:stopHit?'-1':String(r), bar_time:bar.time };
      }
      return { target_r:r,outcome:'not_resolved_in_supplied_window',simulated_r:null };
    }),
  };
}
export function atrAtDecision({ bars, period, decision_time, highest_lookback = 1 }) {
  validateBars(bars);
  if (!Number.isInteger(period) || period < 1 || !Number.isInteger(highest_lookback) || highest_lookback < 1) throw new Error('ATR periods must be positive integers');
  const decision=Date.parse(decision_time);
  if (!Number.isFinite(decision)) throw new Error('Decision time is required');
  const eligible=bars.filter(b=>Date.parse(b.time)<=decision);
  if (eligible.length < period + 1) return { available:false,reason:'Insufficient completed pre-decision candles' };
  const ranges=[];
  for (let i=1;i<eligible.length;i++) {
    const b=eligible[i],prev=eligible[i-1];
    ranges.push([dec(b.high).sub(b.low),dec(b.high).sub(prev.close).abs(),dec(b.low).sub(prev.close).abs()].reduce((a,b)=>a.cmp(b)>0?a:b));
  }
  let atr=sum(ranges.slice(0,period)).div(period);const values=[atr];
  for(const tr of ranges.slice(period)){atr=atr.mul(period-1).add(tr).div(period);values.push(atr);}
  const recent=values.slice(-highest_lookback);const highest=recent.reduce((a,b)=>a.cmp(b)>0?a:b);
  return { available:true,current_atr:atr.toString(),highest_recent_atr:highest.toString(),period,highest_lookback,available_lookback:recent.length,
    decision_time,last_included_candle:eligible.at(-1).time,method:'Wilder ATR, completed candles only' };
}
export function bootstrapExpectancy(values, seed = 42, repetitions = 1000) {
  if (values.length < 30) return { available:false,reason:'At least 30 eligible observations are required',sample_size:values.length };
  let state=seed>>>0;const random=()=>{state=(Math.imul(1664525,state)+1013904223)>>>0;return state/4294967296;};
  const means=[];
  const budget=Math.max(100,Math.min(repetitions,2000,Math.floor(1000000/values.length)));
  for(let i=0;i<budget;i++) {
    let total=dec('0');for(let j=0;j<values.length;j++) total=total.add(values[Math.floor(random()*values.length)]);
    means.push(total.div(values.length));
  }
  means.sort((a,b)=>a.cmp(b));
  return { available:true,mean:sum(values).div(values.length).toString(),lower_95:means[Math.floor(means.length*.025)].toString(),upper_95:means[Math.floor(means.length*.975)].toString(),
    sample_size:values.length,seed,repetitions:means.length,assumption:'IID bootstrap; serial dependence and selection bias are not corrected' };
}

export function accountProgress(account, snapshot) {
  const rules=account.rule_definition||{};
  if (!snapshot) return { status:'unknown',reason:'No account snapshot is available' };
  const profit=known(snapshot.realised_pnl)?dec(snapshot.realised_pnl):known(snapshot.balance)&&known(account.initial_capital)&&known(snapshot.statistics?.external_cash_flow_net)?dec(snapshot.balance).sub(account.initial_capital).sub(snapshot.statistics.external_cash_flow_net):null;
  const result={ status:'unverified',source:snapshot.source,observed_at:snapshot.observed_at,
    balance:snapshot.balance??null,equity:snapshot.equity??null,realised_profit:profit?.toString()??null,
    rule_version:account.rule_version||null,rule_effective_at:account.rule_effective_at||null,
    profit_target_remaining:known(rules.profit_target)&&profit?dec(rules.profit_target).sub(profit).toString():null,
    maximum_loss_headroom:known(snapshot.equity)&&known(account.initial_capital)&&known(rules.maximum_loss)?dec(snapshot.equity).sub(dec(account.initial_capital).sub(rules.maximum_loss)).toString():null,
    daily_loss_headroom:null,challenge_passed:null,warnings:[] };
  if(!account.rule_version||!account.rule_effective_at)result.warnings.push('Applicable account rule version and effective date are not established');
  if(!profit)result.warnings.push('Reported realised P&L or verified external cash flows are needed to derive profit from balance');
  if(!rules.reset_timezone||!known(snapshot.statistics?.daily_start_equity)||!snapshot.statistics?.daily_start_observed_at||!snapshot.observed_at)result.warnings.push('Daily loss cannot be verified without reset timezone and a timestamped day-start equity');
  else if(known(rules.daily_loss_limit)&&known(snapshot.equity)){
    const calendar=new Intl.DateTimeFormat('en-CA',{timeZone:rules.reset_timezone,year:'numeric',month:'2-digit',day:'2-digit'});
    if(calendar.format(new Date(snapshot.observed_at))===calendar.format(new Date(snapshot.statistics.daily_start_observed_at)))result.daily_loss_headroom=dec(snapshot.equity).sub(dec(snapshot.statistics.daily_start_equity).sub(rules.daily_loss_limit)).toString();
    else result.warnings.push('Day-start equity belongs to a different reset day');
  }
  result.warnings.push('Computed headroom is an internal estimate, not official prop-firm compliance');
  return result;
}
