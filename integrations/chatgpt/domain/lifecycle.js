import { known, dec } from './decimal.js';
import { tradeMetrics } from './finance.js';

export const STATES = ['observation','watching','planned','pending_execution','executed','partially_closed','managing','closed','cancelled','invalidated','reviewed','archived'];
export const initialCase = () => ({ lifecycle: 'observation', plan: null, positions: [], observations: [], reviews: [], behaviours: [], lessons: [], hypotheses: [], clarifications: {}, provenance: {} });
const fail = message => { throw new Error(message); };
const open = p => !['closed','reviewed','cancelled'].includes(p.status);
export function applyEvent(original, event) {
  const state = {...initialCase(),...structuredClone(original || {})};
  const { action, data = {}, position_id, user_statement = '', observed_at = null } = event;
  if (!action) fail('Event action is required');
  if (['archived','cancelled','invalidated'].includes(state.lifecycle) && !['note','review','correction','lesson','behaviour'].includes(action)) fail('This case is inactive; create a new case rather than silently reopening it');
  const actualTime = observed_at;
  if (actualTime && (!/[TZ+]/.test(actualTime) || !Number.isFinite(Date.parse(actualTime)))) fail('Observed time needs an explicit timezone');
  const evidence = { user_statement, observed_at: actualTime, provenance: event.provenance || {} };
  if (['observation','note'].includes(action)) state.observations.push({ ...data, ...evidence });
  else if (action === 'watch') { if (!['observation','watching','planned'].includes(state.lifecycle)) fail('Cannot watch an executed or closed case'); state.lifecycle = 'watching'; }
  else if (action === 'plan') {
    if (state.positions.some(open) || ['closed','reviewed'].includes(state.lifecycle)) fail('A plan cannot replace an executed position');
    state.plan = { ...data, ...evidence }; state.lifecycle = 'planned';
  } else if (action === 'pending_execution') { if (!state.plan) fail('Create a plan first'); state.lifecycle = 'pending_execution'; }
  else if (action === 'confirm_execution') {
    if (data.user_confirmed !== true || !['actual_executed','paper_trading','replay','backtest'].includes(data.mode)) fail('Execution needs explicit confirmation and trading mode');
    if (!position_id || state.positions.some(p => p.id === position_id)) fail('Use a unique position ID; retries must reuse the event request ID');
    if (['closed','reviewed'].includes(state.lifecycle)) fail('A closed case cannot silently be reopened');
    const position = { ...data, id: position_id, status: 'executed', execution_confirmed: true,
      original_execution: structuredClone(data), fills: (data.fills || []).map(f => ({ ...f, kind: 'entry' })),
      current_stop: data.initial_stop ?? null, current_target: data.initial_target ?? null,
      actual_entry_time: data.fills?.[0]?.time ?? data.actual_entry_time ?? null, actual_exit_time: null, close_confirmed: false,
      execution_statement: user_statement, modifications: [], corrections: [] };
    if(!position.fills.length&&[position.actual_entry_price,position.initial_quantity,position.actual_entry_time].every(known))position.fills.push({kind:'entry',price:position.actual_entry_price,quantity:position.initial_quantity,time:position.actual_entry_time,...(known(position.entry_fee)?{fee:position.entry_fee}:{})});
    tradeMetrics(position);
    state.positions.push(position); state.lifecycle = 'executed';
  } else if (['fill','modify_stop','modify_target','partial_close','close','clarify','correction'].includes(action)) {
    const position = state.positions.find(p => p.id === position_id);
    if (!position) fail('Select an existing position; do not guess between candidates');
    if (data.user_confirmed !== true) fail('Actual trade changes need explicit user confirmation');
    if (!['clarify','correction'].includes(action) && !open(position)) fail('Closed positions cannot be modified or reopened');
    if (action === 'fill') {
      if ((position.fills || []).some(f => f.kind === 'exit')) fail('Scaling in after an exit needs a separately identified position');
      position.fills.push({ ...data.fill, kind: 'entry' });
    }
    if (action === 'modify_stop' || action === 'modify_target') {
      const field = action === 'modify_stop' ? 'current_stop' : 'current_target';
      let value = data.price;
      if (data.reference === 'price_breakeven') {
        const m = tradeMetrics(position);
        if (!m.average_entry) fail('Actual fills are needed to derive price breakeven');
        value = m.average_entry;
      }
      if (data.reference === 'cost_adjusted_breakeven'&&!known(value)) fail('Cost-adjusted breakeven requires a verified cost model; provide an actual stop price');
      if (!known(value) || dec(value).cmp('0') <= 0) fail('Provide a valid actual modification price');
      position.modifications.push({ field, previous: position[field] ?? null, value,reference:data.reference||'actual_price', reason: data.reason || user_statement, observed_at: actualTime });
      position[field] = value; position.status = 'managing';
    }
    if (action === 'partial_close' || action === 'close') {
      if (data.fill) position.fills.push({ ...data.fill, kind: 'exit' });
      const before = tradeMetrics(position);
      if (action === 'partial_close') {
        if (!data.fill || !before.open_quantity || dec(before.open_quantity).cmp('0') <= 0) fail('Partial close must leave a positive confirmed open quantity');
        position.status = 'partially_closed';
      } else {
        position.status = 'closed'; position.close_confirmed = true;
        position.close_fill_pending=!position.fills.length||before.open_quantity===null||dec(before.open_quantity).cmp('0')!==0;
        position.actual_exit_time = data.fill?.time ?? actualTime;
        for (const field of ['reported_net_pnl','net_pnl_confirmed','costs_included','financing_cost','user_reported_r']) if (field in data) position[field] = data[field];
        position.close_statement = user_statement;
      }
    }
    if (action === 'clarify' || action === 'correction') {
      const allowed = new Set(['direction','initial_stop','initial_target','initial_monetary_risk','currency','financing_cost','reported_net_pnl','net_pnl_confirmed','costs_included','fx_rate','actual_entry_price','initial_quantity','entry_fee','actual_entry_time','actual_exit_time','rule_adherence','user_reported_r','account_id','instrument_id','strategy_version_id']);
      if (action === 'correction' && (!data.target_event_id || !data.reason)) fail('A correction must reference the original event and explain the change');
      const previous = {};
      for (const [field, value] of Object.entries(data.facts || {})) {
        if (!allowed.has(field)) fail(`Unsupported fact ${field}`);
        if (action === 'clarify' && known(position[field]) && JSON.stringify(position[field]) !== JSON.stringify(value)) fail(`Conflicting ${field}; use an explicit correction`);
        previous[field] = position[field] ?? null; position[field] = value;
      }
      if(action==='correction'&&data.replacement_fills){previous.fills=structuredClone(position.fills);position.fills=structuredClone(data.replacement_fills);}
      if (action === 'correction') position.corrections.push({ ...data, previous, ...evidence });
    }
    if(!position.fills.length&&[position.actual_entry_price,position.initial_quantity,position.actual_entry_time].every(known))position.fills.push({kind:'entry',price:position.actual_entry_price,quantity:position.initial_quantity,time:position.actual_entry_time,...(known(position.entry_fee)?{fee:position.entry_fee}:{})});
    if(position.fills.length){position.actual_entry_time=position.fills.find(f=>f.kind==='entry')?.time??position.actual_entry_time;if(['closed','reviewed'].includes(position.status))position.actual_exit_time=position.fills.filter(f=>f.kind==='exit').at(-1)?.time??position.actual_exit_time;}
    const result = tradeMetrics(position);
    if(position.close_confirmed && result.open_quantity === '0') position.close_fill_pending = false;
    if (result.conflicts.some(c => c.includes('unmatched'))) fail('Close quantity does not reconcile');
    state.lifecycle = state.positions.some(open) ? position.status === 'closed' ? 'managing' : position.status : 'closed';
    if(['clarify','correction'].includes(action)&&['archived','cancelled','invalidated'].includes(original?.lifecycle))state.lifecycle=original.lifecycle;
  } else if (action === 'cancel' || action === 'invalidate') {
    if (state.positions.some(open)) fail('An executed position must be closed, not cancelled as an opportunity');
    state.lifecycle = action === 'cancel' ? 'cancelled' : 'invalidated';
  } else if (action === 'review') {
    state.reviews.push({ ...data, ...evidence });
    if (state.lifecycle === 'closed') state.lifecycle = 'reviewed';
  } else if (action === 'behaviour') {
    if(position_id&&!state.positions.some(p=>p.id===position_id))fail('Behaviour must reference a position in this case');
    state.behaviours.push({ ...data, ...evidence,position_id:position_id||null });
  }
  else if (action === 'lesson') state.lessons.push({ ...data, ...evidence, validation_status: data.validation_status || 'proposed' });
  else if (action === 'hypothesis') state.hypotheses.push({ ...data, ...evidence, status: 'hypothesis' });
  else if (action === 'mentorship') {
    if(data.content_type==='verbatim'&&data.transcript_authorised!==true)fail('Verbatim transcript storage requires explicit authorisation');
    state.mentorship ||= [];state.mentorship.push({...data,...evidence});
  }
  else if (action === 'archive') { if (state.positions.some(open)) fail('Open positions cannot be archived'); state.lifecycle = 'archived'; }
  else fail('Unknown case event');
  if (event.provenance) state.provenance = { ...state.provenance, ...event.provenance };
  return state;
}

export function assessCompleteness(entry, { account = {}, instrument = {}, strategy = {},position_contexts={} } = {}) {
  const state = entry.case_state || initialCase();
  const missing = [], optional = [], conflicts = [], derived = {}, questions = [];
  const required = (field, question, reason, priority = 3) => { missing.push(field); questions.push({ field, question, reason, priority }); };
  if (!entry.symbol && !instrument.symbol) optional.push('instrument');
  if (!entry.strategy_id) optional.push('strategy_version');
  if (!state.positions.length) {
    if(entry.entry_kind==='trade'&&entry.status==='confirmed')required('legacy_execution_mode','Was this historical entry an actual executed trade, paper/replay trading, or only a plan?','Legacy confirmation fields do not establish an execution lifecycle.',1);
    if (['pending_execution'].includes(state.lifecycle)) required('execution_confirmation', 'Was this position actually executed, or is it still a plan?', 'A plan cannot enter executed performance.', 1);
    if (state.plan?.atr_buffer && !state.plan.atr_source) required('atr_source', 'Which ATR timeframe and lookback define this buffer?', 'No ATR reading or lookback can be invented.', 6);
  }
  let verified = 0;
  for (const p of state.positions) {
    const ctx=position_contexts[p.id]||{instrument,account};
    const metrics = tradeMetrics(p, ctx.instrument, ctx.account); derived[p.id] = metrics;
    conflicts.push(...metrics.conflicts.map(message => ({ position_id: p.id, message })));
    if (metrics.verified_performance_eligible) verified++;
    if (!p.direction) required(`${p.id}.direction`, 'Was the executed position long or short?', 'Actual direction is not inferred from the plan.', 1);
    if (!metrics.average_entry) {
      if(!known(p.actual_entry_price))required(`${p.id}.actual_entry_price`,'What was your actual entry price?','Execution confirmation does not establish an actual fill price.',3);
      else if(!known(p.initial_quantity))required(`${p.id}.initial_quantity`,'What quantity was actually filled?','Position size is needed for monetary risk.',3);
      else if(!known(p.actual_entry_time))required(`${p.id}.actual_entry_time`,'When was the entry filled, including timezone?','A chart or message capture time does not establish execution time.',3);
    }
    if (!known(p.initial_stop)) required(`${p.id}.initial_stop`, 'What was the actual initial stop loss?', 'Current stop and strategy defaults do not establish original risk.', 4);
    if (!metrics.currency) required(`${p.id}.currency`, 'What is the trading account currency?', 'Monetary amounts cannot be grouped without a currency.', 3);
    if (!metrics.initial_monetary_risk) optional.push(`${p.id}.initial_monetary_risk`);
    if (['closed','reviewed'].includes(p.status) && !metrics.net_realised_pnl) required(`${p.id}.net_pnl`, 'What was the final net P&L after all costs?', 'Realised performance needs verified net results or complete fills and costs.', 3);
    if(p.close_fill_pending)optional.push(`${p.id}.exit_fill_reconciliation`);
    if (['closed','reviewed'].includes(p.status) && !p.actual_exit_time && !p.fills.some(f => f.kind === 'exit')) optional.push(`${p.id}.actual_exit_time`);
  }
  questions.sort((a,b) => a.priority - b.priority);
  const next = questions[0];
  return {
    entry_id: entry.id, entry_type: entry.entry_kind, lifecycle_status: state.lifecycle,
    completeness: { execution: state.positions.length > 0, strategy: !!entry.strategy_id, account: !!entry.account_id, evidence: entry.attachment_count > 0 },
    missing_required_fields: missing, missing_optional_fields: optional,
    derived_fields: derived, data_conflicts: conflicts, field_uncertainty: state.provenance,
    suggested_follow_up_question: next?.question ?? null, question_reason: next?.reason ?? null,
    question_position_id: next?.field?.split('.')[0] ?? null,
    can_save: true, can_calculate_metrics: Object.values(derived).some(m => [m.average_entry,m.net_realised_pnl,m.initial_monetary_risk].some(known)),
    can_enter_verified_performance: verified > 0 && !conflicts.length,
    retrieved_context: { strategy_rules: strategy.rules || null, account_currency: account.currency || null, instrument_specs_available: known(instrument.contract_multiplier) },
  };
}
