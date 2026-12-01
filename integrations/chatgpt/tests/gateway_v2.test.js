import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { createJournal, validateTool, validate, tools } from '../core.js';
import { v2Tools, strategyRules } from '../shared/schemas.js';
import { validateChartSpec } from '../shared/chart.js';
import { TEMPLATES } from '../shared/templates.js';
import worker from '../worker/index.js';

const owner = '00000000-0000-4000-8000-000000000001';
const entryId = '00000000-0000-4000-8000-000000000020';
const origin = 'https://trading-journal-tools.saanyan002.chatgpt.site';
const reply = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
const rid = '3f1c2b9e-7a51-4e7e-9a0f-0c7c3d2b1a01';

test('every v2 tool has a closed schema and every mutation requires request_id', () => {
  for (const t of v2Tools) {
    assert.equal(t.inputSchema.type, 'object', t.name);
    assert.equal(t.inputSchema.additionalProperties, false, t.name);
    if (t.mutating) assert.ok(t.inputSchema.required.includes('request_id'), `${t.name} must require request_id`);
    assert.ok(!('owner_id' in t.inputSchema.properties), `${t.name} must not accept owner_id`);
  }
  const names = tools.map(t => t.name);
  assert.equal(new Set(names).size, names.length, 'tool names are unique');
  assert.equal(names.some(n => /delete|remove|order|place/.test(n)), false, 'no deletion or broker-order tools');
});

test('arguments cannot choose an owner or smuggle unknown fields', () => {
  assert.throws(() => validateTool('get_journal_case', { entry_id: entryId, owner_id: owner }), { code: 'INVALID_ARGUMENTS' });
  assert.throws(() => validateTool('confirm_execution', { request_id: rid, entry_id: entryId, confirmation: { source: 'user_confirmed' }, sql: 'drop table' }), { code: 'INVALID_ARGUMENTS' });
});

test('a chart drawing cannot be submitted as execution confirmation', () => {
  assert.throws(() => validateTool('confirm_execution', { request_id: rid, entry_id: entryId, confirmation: { source: 'screenshot_visible', statement: 'drawn long' } }), { code: 'INVALID_ARGUMENTS' });
  validateTool('confirm_execution', { request_id: rid, entry_id: entryId, confirmation: { source: 'user_confirmed', statement: 'I have executed.' } });
});

test('invalid prices and provenance values are rejected before the database', () => {
  assert.throws(() => validateTool('modify_stop', { request_id: rid, trade_id: entryId, new_stop: -1 }), { code: 'INVALID_ARGUMENTS' });
  assert.throws(() => validateTool('set_trade_facts', { request_id: rid, trade_id: entryId, initial_stop: 1.2, provenance: { initial_stop: 'gut_feeling' } }), { code: 'INVALID_ARGUMENTS' });
  assert.throws(() => validateTool('close_trade', { request_id: rid, trade_id: entryId, net_pnl: 10, pnl_currency: 'pounds' }), { code: 'INVALID_ARGUMENTS' });
});

test('v2 calls go to the single dispatcher with the resolved owner and request key', async () => {
  let seen;
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async (url, opts) => { seen = { url, body: JSON.parse(opts.body) }; return reply({ ok: true, record_id: 'x' }); } });
  await journal.call(owner, 'create_journal_case', { request_id: rid, title: 'GBPUSD' }, origin);
  assert.ok(seen.url.endsWith('/rest/v1/rpc/journal_tool'));
  assert.equal(seen.body.p_owner, owner);
  assert.equal(seen.body.p_tool, 'create_journal_case');
  assert.equal(seen.body.p_request_key, rid);
  assert.deepEqual(seen.body.p_args, { title: 'GBPUSD' });
  assert.equal(seen.body.p_actor, 'chatgpt');
});

test('database rule violations surface as typed tool errors with details', async () => {
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async () => reply({ code: 'P0001', message: 'This case already has an open position in that direction.', hint: 'POSSIBLE_DUPLICATE', details: '{"open_trades":[{"trade_id":"t"}]}' }, 400) });
  await assert.rejects(journal.call(owner, 'confirm_execution', { request_id: rid, entry_id: entryId, confirmation: { source: 'user_confirmed', statement: 'done' } }, origin),
    e => e.code === 'POSSIBLE_DUPLICATE' && e.status === 409 && e.details.open_trades.length === 1);
  const generic = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async () => reply({ code: '42P01', message: 'relation "secret_table" does not exist' }, 400) });
  await assert.rejects(generic.call(owner, 'get_journal_profile', {}, origin), e => e.code === 'BACKEND_ERROR' && !e.message.includes('secret_table'));
});

test('legacy v1 tools no longer write trade facts outside the trade lifecycle', async () => {
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async () => { throw Error('must not reach backend'); } });
  await assert.rejects(journal.call(owner, 'create_journal_entry', { title: 'x', client_request_id: 'a', entry_price: 1.2 }, origin), { code: 'USE_TRADE_TOOLS' });
  await assert.rejects(journal.call(owner, 'update_journal_entry', { entry_id: entryId, expected_revision: 1, changes: { status: 'confirmed' } }, origin), { code: 'USE_TRADE_TOOLS' });
});

test('chart specs: honest accuracy classes and valid geometry only', () => {
  const ok = validateChartSpec({ accuracy_class: 'approximate_from_image', price_path: [[0, 0.2], [0.5, 0.6], [1, 0.4]],
    trendlines: [{ id: 't1', origin_timeframe: '15m', points: [[0, 0.7], [1, 0.3]] }, { id: 't2', origin_timeframe: 'unknown', points: [[0, 0.1], [1, 0.3]] }],
    positions: [{ id: 'p', direction: 'long', basis: 'planned', entry: 0.4, stop: 0.3, target: 0.6 }] });
  assert.equal(ok.valid, true, ok.errors.join('; '));
  assert.ok(ok.warnings.some(w => w.includes('origin timeframe unknown')));
  const cases = [
    [{ accuracy_class: 'approximate_from_image', candles: [{ o: 1, h: 2, l: 0.5, c: 1.5 }] }, 'candles'],
    [{ accuracy_class: 'conceptual_schematic', axes: { y: 'price' }, price_path: [[0, 1.3], [1, 1.31]] }, 'axes.y'],
    [{ accuracy_class: 'calibrated', price_path: [[0, 1.3], [1, 1.31]] }, 'calibration.price_points'],
    [{ accuracy_class: 'approximate_from_image', trendlines: [{ id: 't', points: [[0, 0], [1, 1]] }] }, 'origin_timeframe'],
    [{ accuracy_class: 'approximate_from_image', positions: [{ direction: 'long', basis: 'planned', entry: 0.5, stop: 0.6 }] }, 'stop'],
    [{ accuracy_class: 'approximate_from_image', positions: [{ direction: 'long', basis: 'drawn', entry: 0.5, stop: 0.4 }] }, 'basis'],
    [{ accuracy_class: 'approximate_from_image', price_path: [[0, 1.2], [1, 0.5]] }, 'within [0, 1]'],
    [{ accuracy_class: 'verified_market_data', axes: { y: 'price' } }, 'data_source'],
    [{ accuracy_class: 'looks_right' }, 'accuracy_class'],
  ];
  for (const [spec, fragment] of cases) {
    const r = validateChartSpec(spec);
    assert.equal(r.valid, false, JSON.stringify(spec));
    assert.ok(r.errors.some(e => e.includes(fragment)), `${fragment} not in ${r.errors.join(' | ')}`);
  }
});

test('invalid reconstructions are rejected without a backend call', async () => {
  let calls = 0;
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async () => { calls++; return reply({}); } });
  await assert.rejects(journal.call(owner, 'save_chart_reconstruction', { request_id: rid, entry_id: entryId, accuracy_class: 'approximate_from_image', spec: { accuracy_class: 'approximate_from_image', candles: [] } }, origin), { code: 'INVALID_RECONSTRUCTION' });
  assert.equal(calls, 0);
  const r = await journal.call(owner, 'validate_chart_reconstruction', { spec: { accuracy_class: 'conceptual_schematic', price_path: [[0, 0], [1, 1]] } }, origin);
  assert.equal(r.valid, true);
  assert.equal(calls, 0);
});

test('the MTF trendline template is structure only and fits the strategy schema', async () => {
  const journal = createJournal({ url: 'https://db.invalid', key: 'k', fetcher: async () => { throw Error('no backend'); } });
  const t = await journal.call(owner, 'get_strategy_template', { template: 'mtf_trendlines' }, origin);
  assert.match(t.status_note, /not a validated/);
  validate(strategyRules, TEMPLATES.mtf_trendlines.rules, 'rules');
  assert.ok(t.rules.rules.some(r => r.definition_status === 'ambiguous'), 'discretionary rules start ambiguous until the user defines them');
});

test('image attachments return a storage receipt with the checksum', async () => {
  const png = Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);
  const b64 = Buffer.from(png).toString('base64');
  let inserted;
  const journal = createJournal({ url: 'https://db.invalid', key: 'k', fetcher: async (url, opts = {}) => {
    const u = new URL(url);
    if (u.pathname.startsWith('/storage/')) return reply({ Key: 'ok' });
    if (opts.method === 'POST') { inserted = JSON.parse(opts.body); return reply([{ id: 'a1', ...inserted }]); }
    return reply(u.searchParams.get('object_path') ? [] : [{ id: entryId, owner_id: owner }]);
  } });
  const r = await journal.call(owner, 'attach_chart_image', { entry_id: entryId, filename: 'chart.png', image_base64: b64, role: 'original_chart' }, origin);
  assert.equal(r.receipt.stored, true);
  assert.equal(r.receipt.sha256.length, 64);
  assert.equal(inserted.sha256, r.receipt.sha256);
  assert.equal(inserted.role, 'original_chart');
  assert.ok(inserted.object_path.startsWith(`${owner}/${entryId}/${r.receipt.sha256}`));
});

test('the MCP server announces the operating protocol', async () => {
  const r = await worker.fetch(new Request(`${origin}/mcp`, { method: 'POST', body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} }) }), {});
  const { result } = await r.json();
  assert.match(result.instructions, /Retrieve -> Observe -> Derive -> Validate -> Ask/);
  assert.match(result.instructions, /NOT an executed trade/);
});

test('Sites copy of core.js and shared modules is identical to the Edge Function source', async () => {
  const a = new URL('../', import.meta.url);
  const b = new URL('../../../supabase/functions/journal-gateway/', import.meta.url);
  assert.equal(await readFile(new URL('core.js', a), 'utf8'), await readFile(new URL('core.js', b), 'utf8'));
  const files = await readdir(new URL('shared/', b));
  assert.deepEqual((await readdir(new URL('shared/', a))).sort(), files.sort());
  for (const f of files) assert.equal(await readFile(new URL(`shared/${f}`, a), 'utf8'), await readFile(new URL(`shared/${f}`, b), 'utf8'), f);
});
