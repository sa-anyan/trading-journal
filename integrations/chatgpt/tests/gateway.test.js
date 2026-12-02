import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { createJournal, validateTool, imageType, tools } from '../core.js';
import worker from '../worker/index.js';
import { page } from '../worker/page.js';

const owner = '00000000-0000-4000-8000-000000000001';
const entryId = '00000000-0000-4000-8000-000000000020';
const origin = 'https://trading-journal-tools.saanyan002.chatgpt.site';
const reply = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
test('tool schemas reject caller-selected ownership, overlarge reads and invalid trade facts', () => {
  for (const args of [
    { title: 'Chart', client_request_id: 'one', owner_id: owner },
    { title: 'Chart', client_request_id: 'one', quantity: -1 },
    { title: 'Chart', client_request_id: 'one', occurred_at: '2026-12-01 10:00' },
    { title: ' ', client_request_id: 'one' },
  ]) assert.throws(() => validateTool('create_journal_entry', args), { code: 'INVALID_ARGUMENTS' });
  assert.throws(() => validateTool('list_journal_entries', { limit: 5000 }));
  assert.throws(() => validateTool('create_journal_entry', { title: 'Missing retry ID' }));
  assert.ok(tools.length >= 10);
});
test('every entry read is scoped to the resolved owner', async () => {
  let seen;
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async url => { seen = new URL(url); return reply([]); } });
  await assert.rejects(journal.call(owner, 'get_journal_entry', { entry_id: entryId }, origin), { code: 'NOT_FOUND' });
  assert.equal(seen.searchParams.get('owner_id'), `eq.${owner}`);
  assert.equal(seen.searchParams.get('id'), `eq.${entryId}`);
});
test('stale updates are conflicts and cannot overwrite a newer revision', async () => {
  const calls = [];
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async (url, opts) => { calls.push([new URL(url), opts]); return reply(opts.method === 'PATCH' ? [] : [{ id: entryId, revision: 3 }]); } });
  await assert.rejects(journal.call(owner, 'update_journal_entry', { entry_id: entryId, expected_revision: 2, changes: { notes: 'stale' } }, origin), { code: 'CONFLICT' });
  const [url] = calls.find(([,opts]) => opts.method === 'PATCH');
  assert.equal(url.searchParams.get('owner_id'), `eq.${owner}`);
  assert.equal(url.searchParams.get('revision'), 'eq.2');
});
test('create retries return the same draft but changed payloads conflict', async () => {
  const prior = { id: entryId, title: 'Chart', client_request_id: 'one', status: 'draft', source: 'chatgpt' };
  let writes = 0;
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async (url, opts) => { if (opts.method === 'POST') writes++; return reply([prior]); } });
  assert.equal((await journal.call(owner, 'create_journal_entry', { title: 'Chart', client_request_id: 'one' }, origin)).id, entryId);
  assert.equal(writes, 0);
  await assert.rejects(journal.call(owner, 'create_journal_entry', { title: 'Changed chart', client_request_id: 'one' }, origin), { code: 'CONFLICT' });
});
test('new entries always use the resolved owner and draft status', async () => {
  let inserted;
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async (url, opts) => { if (opts.method === 'POST') { inserted = JSON.parse(opts.body); return reply([inserted]); } return reply([]); } });
  await journal.call(owner, 'create_journal_entry', { title: 'Chart', client_request_id: 'one' }, origin);
  assert.equal(inserted.owner_id, owner);
  assert.equal(inserted.status, 'draft');
  assert.equal(inserted.source, 'chatgpt');
});
test('summary uses a server-only aggregate with the resolved owner', async () => {
  let seen;
  const journal = createJournal({ url: 'https://db.invalid', key: 'server-key', fetcher: async (url, opts) => { seen = { url, body: JSON.parse(opts.body) }; return reply({ entries: 0 }); } });
  assert.deepEqual(await journal.call(owner, 'get_dashboard_summary', {}, origin), { entries: 0 });
  assert.ok(seen.url.endsWith('/rpc/journal_gateway_summary'));
  assert.equal(seen.body.p_owner_id, owner);
});
test('image content is checked rather than trusting filename extensions', () => {
  assert.throws(() => imageType(new TextEncoder().encode('<script>alert(1)</script>')), { code: 'INVALID_IMAGE' });
  assert.deepEqual(imageType(Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWZ0AAAAASUVORK5CYII=','base64')), ['image/png', 'png']);
  assert.throws(()=>imageType(Uint8Array.from([137,80,78,71,13,10,26,10])),{code:'INVALID_IMAGE'});
});
test('optional trade facts can be cleared and no deletion tool is exposed', () => {
  validateTool('update_journal_entry', { entry_id: entryId, expected_revision: 1, changes: { strategy_id: null, net_pnl: null } });
  assert.equal(tools.some(t => t.name.includes('delete') || t.name.includes('remove')), false);
});
test('unauthenticated MCP calls fail before any backend request', async () => {
  const oldFetch = globalThis.fetch; let calls = 0;
  globalThis.fetch = async () => { calls++; throw Error('Must not call backend'); };
  try {
    const r = await worker.fetch(new Request(`${origin}/mcp`, { method: 'POST', body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'get_dashboard_summary', arguments: {} } }) }), { JOURNAL_GATEWAY_KEY: 'private' });
    const data = await r.json();
    assert.equal(data.result.isError, true);
    assert.equal(JSON.parse(data.result.content[0].text).code, 'SIGN_IN_REQUIRED');
    assert.equal(calls, 0);
  } finally { globalThis.fetch = oldFetch; }
});
test('browser writes reject foreign origins', async () => {
  const r = await worker.fetch(new Request(`${origin}/api/call`, { method: 'POST', headers: { Origin: 'https://attacker.invalid', 'oai-authenticated-user-id': 'trusted-user' }, body: '{}' }), {});
  assert.equal(r.status, 403);
});
test('bridge identity comes from trusted platform headers, never request JSON', async () => {
  const oldFetch = globalThis.fetch; let posted;
  globalThis.fetch = async (url, options) => { posted = JSON.parse(options.body); return reply({ connected: true }); };
  try {
    const r = await worker.fetch(new Request(`${origin}/api/link`, { method: 'POST', headers: { Origin: origin, 'oai-authenticated-user-id': 'real-user', 'oai-authenticated-user-email': 'chatgpt@example.invalid' }, body: JSON.stringify({ email: 'journal@example.invalid', password: 'test-only', subject: 'forged-user' }) }), { JOURNAL_GATEWAY_KEY: 'private' });
    assert.equal(r.status, 200);
    assert.equal(posted.subject, 'real-user');
    assert.equal(posted.email, 'chatgpt@example.invalid');
    assert.equal(posted.login_email, 'journal@example.invalid');
  } finally { globalThis.fetch = oldFetch; }
});
test('MCP discovery works and the browser page script parses', async () => {
  const r = await worker.fetch(new Request(`${origin}/mcp`, { method: 'POST', body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list' }) }), {});
  assert.equal((await r.json()).result.tools.length, tools.length);
  new vm.Script(page.match(/<script>([\s\S]*?)<\/script>/)[1]);
});
