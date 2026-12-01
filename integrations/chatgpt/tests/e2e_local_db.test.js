// End-to-end: the real gateway code (validation, routing, error mapping)
// driving the real database functions in a throwaway local PostgreSQL built by
// supabase/tests/run_local.sh. PostgREST is replaced by a minimal shim that
// forwards rpc/journal_tool to psql and reproduces PostgREST's error shape.
//
//   TJ_E2E_DB=tj_test PGHOST=/tmp/pg PGPORT=5433 PGUSER=postgres npm test
//
// Skipped when TJ_E2E_DB is not set.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { createJournal } from '../core.js';

const db = process.env.TJ_E2E_DB;
const origin = 'https://trading-journal-tools.saanyan002.chatgpt.site';

function psql(sql, vars = {}) {
  const args = ['-X', '-q', '-t', '-A', '-v', 'ON_ERROR_STOP=1', '-d', db];
  for (const [k, v] of Object.entries(vars)) args.push('-v', `${k}=${v}`);
  // Variables are only interpolated in SQL read from stdin, not from -c.
  return execFileSync('psql', args, { input: sql, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
}

function shim() {
  return async (url, opts = {}) => {
    const path = new URL(url).pathname;
    if (path !== '/rest/v1/rpc/journal_tool') throw Error(`shim does not serve ${path}`);
    const b = JSON.parse(opts.body);
    try {
      // The gateway runs as service_role through PostgREST; do the same here.
      const out = execFileSync('psql', ['-X', '-q', '-t', '-A', '-v', 'ON_ERROR_STOP=1', '-d', db,
        '-v', `owner=${b.p_owner}`, '-v', `tool=${b.p_tool}`, '-v', `args=${JSON.stringify(b.p_args)}`, '-v', `key=${b.p_request_key ?? ''}`],
        { input: "set role service_role; select public.journal_tool(:'owner'::uuid, :'tool', :'args'::jsonb, nullif(:'key', ''), 'chatgpt');", encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] });
      return new Response(out.trim(), { status: 200, headers: { 'Content-Type': 'application/json' } });
    } catch (e) {
      const err = String(e.stderr || '');
      const message = (err.match(/ERROR:\s+(.*)/) || [])[1] || 'error';
      const hint = (err.match(/HINT:\s+(.*)/) || [])[1];
      const details = (err.match(/DETAIL:\s+(.*)/) || [])[1];
      return new Response(JSON.stringify({ code: hint ? 'P0001' : 'XX000', message, hint, details }), { status: 400 });
    }
  };
}

test('primary acceptance workflow through the gateway', { skip: !db && 'set TJ_E2E_DB to run against a local database' }, async () => {
  const owner = randomUUID();
  psql(`insert into auth.users(id, email, email_confirmed_at) values (:'o', :'e', now())`, { o: owner, e: `e2e-${owner}@example.invalid` });
  const j = createJournal({ url: 'https://local.invalid', key: 'unused', fetcher: shim() });
  const call = (name, args) => j.call(owner, name, args, origin);
  const key = () => randomUUID();

  // 1. Strategy through conversation, retrieved later
  const sv = await call('create_strategy_draft', { request_id: key(), name: 'MTF Trendlines', original_explanation: 'I trade 15M and 1H trendlines and target 2R.',
    rules: { defaults: { target_r: 2 }, rules: [{ id: 'target_2r', category: 'target', text: 'Fixed 2R', required: true, kind: 'quantitative', definition_status: 'agreed' }] } });
  await call('lock_strategy_version', { request_id: key(), version_id: sv.record_id, expected_revision: 1 });
  const found = await call('get_strategy', { name: 'mtf trendlines' });
  assert.equal(found.data.versions[0].status, 'locked');
  await call('create_trading_account', { request_id: key(), name: 'Demo', account_type: 'demo', currency: 'USD', initial_capital: 10000 });

  // 2-3. Chart, observation, plan
  const c = await call('create_journal_case', { request_id: key(), title: 'EURUSD breakout', symbol: 'EUR/USD', strategy_version_id: sv.record_id });
  const obs = await call('add_market_observation', { request_id: key(), entry_id: c.record_id, directional_bias: 'bullish', user_bias: 'bullish', ai_bias: 'bullish',
    scenarios: [{ id: 's1', direction: 'long', trigger: '3M retest' }], trendlines: [{ id: 't1', origin_timeframe: '15m' }], user_reasoning: 'Waiting for a 3M retest.' });
  const plan = await call('create_trade_plan', { request_id: key(), entry_id: c.record_id, observation_id: obs.record_id, scenario_id: 's1', direction: 'long',
    planned_entry: 1.1, planned_stop: 1.098, provenance: { planned_entry: 'screenshot_visible', planned_stop: 'screenshot_visible' } });

  // 4. Execution; retry does not duplicate; question asked
  const execArgs = { request_id: key(), entry_id: c.record_id, plan_id: plan.record_id, confirmation: { source: 'user_confirmed', statement: 'I have executed.' } };
  const t = await call('confirm_execution', execArgs);
  const retry = await call('confirm_execution', execArgs);
  assert.equal(retry.duplicate, true);
  assert.equal(retry.record_id, t.record_id);
  assert.equal(t.data.avg_entry_price, null, 'no hypothetical price copied into the fill');
  assert.equal(t.next_question.field, 'entry_price');
  const answered = await call('set_trade_facts', { request_id: key(), trade_id: t.record_id, entry_price: 1.1002, entry_quantity: 1,
    initial_stop: 1.0982, initial_risk_amount: 200, provenance: { entry_price: 'user_confirmed', entry_quantity: 'user_confirmed', initial_stop: 'user_confirmed', initial_risk_amount: 'user_confirmed' } });
  assert.equal(Number(answered.data.calculations.metrics.initial_risk_distance).toFixed(4), '0.0020');

  // 5-6. Stop modification preserves the original
  const moved = await call('modify_stop', { request_id: key(), trade_id: t.record_id, breakeven: 'price', user_statement: 'Moved my stop to breakeven.' });
  assert.equal(Number(moved.data.current_stop), 1.1002);
  assert.equal(Number(moved.data.initial_stop), 1.0982);

  // 7. Close with confirmed P&L -> verified metrics
  const closed = await call('close_trade', { request_id: key(), trade_id: t.record_id, price: 1.1042, net_pnl: 400, pnl_currency: 'USD', reported_r: 2,
    provenance: { price: 'user_confirmed', net_pnl: 'user_confirmed' } });
  assert.equal(Number(closed.data.calculations.metrics.realised_r), 2);
  assert.equal(closed.data.calculations.verified_stats_eligible, true);
  const perf = await call('get_performance', { group_by: ['strategy_version'] });
  assert.equal(perf.data.groups.length, 1);
  assert.equal(Number(perf.data.groups[0].net_pnl), 400);

  // 8. Outcome review keeps the original prediction
  const review = await call('record_outcome_review', { request_id: key(), observation_id: obs.record_id, scenario_results: [{ scenario_id: 's1', status: 'triggered', target_reached: true }], directional_result: 'correct' });
  assert.equal(review.data.original_prediction_unchanged.directional_bias, 'bullish');

  // Typed errors come back through the gateway
  await assert.rejects(call('add_market_observation', { request_id: key(), entry_id: c.record_id, directional_bias: 'bearish' }), { code: 'HINDSIGHT_PROTECTED' });
  await assert.rejects(call('confirm_execution', { ...execArgs, confirmation: { source: 'user_confirmed', statement: 'x' } }), { code: 'IDEMPOTENCY_CONFLICT' });

  // 10. Another user sees nothing
  const other = randomUUID();
  psql(`insert into auth.users(id, email, email_confirmed_at) values (:'o', :'e', now())`, { o: other, e: `e2e-${other}@example.invalid` });
  await assert.rejects(j.call(other, 'get_journal_case', { entry_id: c.record_id }, origin), { code: 'NOT_FOUND' });
});
