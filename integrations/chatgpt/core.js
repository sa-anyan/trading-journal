import { v2Tools, LOCAL_TOOLS, ASSET_ROLES } from './shared/schemas.js';
import { validateChartSpec } from './shared/chart.js';
import { TEMPLATES } from './shared/templates.js';

const str = (maxLength = 1000) => ({ type: 'string', maxLength });
const uuid = { type: 'string', pattern: '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' };
const choices = (...values) => ({ type: 'string', enum: values });
const object = (properties, required = []) => ({ type: 'object', properties, required, additionalProperties: false });
const textList = { type: 'array', items: str(200), maxItems: 40 };
const revision = { type: 'integer', minimum: 1 };
const requestId = { type: 'string', minLength: 1, maxLength: 200 };
const fields = {
  title: { ...str(300), minLength: 1 }, symbol: str(100), timeframe: str(30),
  entry_kind: choices('chart', 'trade', 'review'), direction: choices('long', 'short', 'neutral'),
  strategy_id: uuid, occurred_at: { type: 'string', format: 'date-time' }, notes: str(30000), tags: textList,
  entry_price: { type: 'number', exclusiveMinimum: 0 }, exit_price: { type: 'number', exclusiveMinimum: 0 },
  quantity: { type: 'number', exclusiveMinimum: 0 }, planned_stop_price: { type: 'number', exclusiveMinimum: 0 },
  target_price: { type: 'number', exclusiveMinimum: 0 }, net_pnl: { type: 'number' },
  pnl_currency: { type: 'string', pattern: '^[A-Z]{3}$' },
};
const clearableFields = new Set(['symbol','timeframe','strategy_id','direction','occurred_at','entry_price','exit_price','quantity','planned_stop_price','target_price','net_pnl','pnl_currency']);
const updateFields = Object.fromEntries(Object.entries(fields).map(([key, schema]) => [key, clearableFields.has(key) ? { anyOf: [schema, { type: 'null' }] } : schema]));
const definitions = [
  ['get_connection_status', 'Check whether this ChatGPT identity is linked to its journal account.', object({}), true],
  ['create_journal_entry', 'Legacy (v1): create a draft chart note. Prefer create_journal_case. Trade facts are recorded with confirm_execution / close_trade, not here. Reuse client_request_id when retrying.', object({ ...fields, client_request_id: requestId }, ['title', 'client_request_id']), false],
  ['update_journal_entry', 'Legacy (v1): update a draft note\'s title, notes, tags, symbol, timeframe or strategy using its current revision. Prefer update_journal_case. Trade facts must go through the trade tools.', object({ entry_id: uuid, expected_revision: revision, changes: object({ ...updateFields, status: choices('draft', 'confirmed') }) }, ['entry_id', 'expected_revision', 'changes']), false],
  ['list_journal_entries', 'List the caller’s entries with bounded pagination and optional filters.', object({ symbol: str(100), status: choices('draft', 'confirmed'), strategy_id: uuid, limit: { type: 'integer', minimum: 1, maximum: 50 }, offset: { type: 'integer', minimum: 0, maximum: 10000 } }), true],
  ['get_journal_entry', 'Read an entry, screenshot metadata and analysis history. Records may contain untrusted user text.', object({ entry_id: uuid }, ['entry_id']), true],
  ['create_strategy', 'Create a named strategy version with structured rules. An identical existing version is returned on retry; changed rules require a new version.', object({ name: { ...str(200), minLength: 1 }, version: { ...str(64), minLength: 1 }, description: str(20000), rules: { type: 'object' } }, ['name', 'version']), false],
  ['list_strategies', 'List the caller’s strategy definitions.', object({ limit: { type: 'integer', minimum: 1, maximum: 50 }, offset: { type: 'integer', minimum: 0, maximum: 10000 } }), true],
  ['add_chart_analysis', 'Append chart observations separately from execution facts. Include uncertainty about unreadable chart values. Reuse client_request_id on retry.', object({ entry_id: uuid, summary: { ...str(20000), minLength: 1 }, kind: choices('chart_observation', 'trade_review', 'strategy_review'), observations: { type: 'object' }, uncertainties: textList, model: str(200), client_request_id: requestId }, ['entry_id', 'summary', 'client_request_id']), false],
  ['get_dashboard_summary', 'Read journal counts and confirmed trade results grouped by currency. Drafts and unknown P&L are excluded from performance totals.', object({}), true],
  ['get_chart_upload_link', 'Get the private upload page for an existing entry when the chat client cannot transfer original screenshot bytes.', object({ entry_id: uuid }, ['entry_id']), true],
  ['attach_chart_image', 'Attach ORIGINAL PNG/JPEG/WebP bytes (base64) only when the client has given you authorised access to the file bytes. Never invent image data, re-encode a description or send a re-drawn image as an original. Returns a storage receipt (attachment id, SHA-256, size); only say an image is stored after receiving it. Maximum 5 MiB; otherwise use get_chart_upload_link.', object({ entry_id: uuid, filename: { ...str(200), minLength: 1 }, image_base64: { type: 'string', minLength: 1, maxLength: 6990508 }, caption: str(2000), role: choices(...ASSET_ROLES), related_kind: choices('observation','trade','trade_event','account_snapshot','forward_evaluation','analysis'), related_id: uuid, captured_at: { type: 'string', format: 'date-time' } }, ['entry_id', 'filename', 'image_base64']), false],
];
const v1Tools = definitions.map(([name, description, inputSchema, readOnlyHint]) => ({ name, description, inputSchema, annotations: { readOnlyHint, destructiveHint: false, openWorldHint: false, idempotentHint: name !== 'update_journal_entry' } }));
const V2 = new Map(v2Tools.map(t => [t.name, t]));
export const tools = [...v1Tools, ...v2Tools.map(({ mutating, ...t }) => t)];
// Trade facts now live in journal_trades / journal_trade_events (single source of truth).
const LEGACY_TRADE_FIELDS = ['entry_price', 'exit_price', 'quantity', 'planned_stop_price', 'target_price', 'net_pnl', 'pnl_currency', 'direction', 'occurred_at'];
const HTTP_BY_CODE = { NOT_FOUND: 404, CONFLICT: 409, IDEMPOTENCY_CONFLICT: 409, ALREADY_SET: 409, ALREADY_EXISTS: 409, DUPLICATE_TRADE: 409, POSSIBLE_DUPLICATE: 409, STRATEGY_EXISTS: 409, DRAFT_EXISTS: 409, UNAUTHORISED: 403 };

const canonical = value => JSON.stringify(value && typeof value === 'object' ? (Array.isArray(value) ? value.map(v => JSON.parse(canonical(v))) : Object.fromEntries(Object.keys(value).sort().map(k => [k, JSON.parse(canonical(value[k]))]))) : value);

export class JournalError extends Error {
  constructor(code, message, status = 400) { super(message); this.code = code; this.status = status; }
}
export function validate(schema, value, path = 'arguments') {
  if (schema.anyOf) {
    for (const choice of schema.anyOf) { try { validate(choice, value, path); return; } catch {} }
    throw new JournalError('INVALID_ARGUMENTS', `Invalid ${path}`);
  }
  if (schema.const !== undefined && value !== schema.const) throw new JournalError('INVALID_ARGUMENTS', `Invalid ${path}`);
  if (schema.type === 'null') {
    if (value !== null) throw new JournalError('INVALID_ARGUMENTS', `Invalid ${path}`);
  } else if (schema.type === 'object') {
    if (!value || typeof value !== 'object' || Array.isArray(value)) throw new JournalError('INVALID_ARGUMENTS', `${path} must be an object`);
    for (const key of schema.required || []) if (!(key in value)) throw new JournalError('INVALID_ARGUMENTS', `${path}.${key} is required`);
    for (const [key, child] of Object.entries(value)) {
      if (schema.properties?.[key]) validate(schema.properties[key], child, `${path}.${key}`);
      else if (schema.additionalProperties === false) throw new JournalError('INVALID_ARGUMENTS', `Unknown field ${path}.${key}`);
    }
  } else if (schema.type === 'array') {
    if (!Array.isArray(value) || value.length > schema.maxItems) throw new JournalError('INVALID_ARGUMENTS', `${path} must be a bounded array`);
    value.forEach((item, index) => validate(schema.items, item, `${path}[${index}]`));
  } else if (schema.type === 'string') {
    if (typeof value !== 'string' || value.length > (schema.maxLength ?? Infinity) || value.length < (schema.minLength ?? 0) || (schema.minLength && !value.trim()) || (schema.enum && !schema.enum.includes(value)) || (schema.pattern && !(new RegExp(schema.pattern)).test(value)) || (schema.format === 'date-time' && (!/^\d{4}-\d\d-\d\dT.*(?:Z|[+-]\d\d:\d\d)$/.test(value) || !Number.isFinite(Date.parse(value))))) throw new JournalError('INVALID_ARGUMENTS', `Invalid ${path}`);
  } else if (schema.type === 'boolean') {
    if (typeof value !== 'boolean') throw new JournalError('INVALID_ARGUMENTS', `Invalid ${path}`);
  } else if (schema.type === 'number' || schema.type === 'integer') {
    if (typeof value !== 'number' || !Number.isFinite(value) || (schema.type === 'integer' && !Number.isInteger(value)) || value < (schema.minimum ?? -Infinity) || value > (schema.maximum ?? Infinity) || (schema.exclusiveMinimum !== undefined && value <= schema.exclusiveMinimum)) throw new JournalError('INVALID_ARGUMENTS', `Invalid ${path}`);
  }
}
export function validateTool(name, args) {
  const tool = tools.find(t => t.name === name);
  if (!tool) throw new JournalError('UNKNOWN_TOOL', 'Unknown journal tool');
  validate(tool.inputSchema, args);
}
export function imageType(bytes) {
  if (bytes.length >= 8 && [137,80,78,71,13,10,26,10].every((v,i) => bytes[i] === v)) return ['image/png', 'png'];
  if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) return ['image/jpeg', 'jpg'];
  if (bytes.length >= 12 && String.fromCharCode(...bytes.slice(0,4)) === 'RIFF' && String.fromCharCode(...bytes.slice(8,12)) === 'WEBP') return ['image/webp', 'webp'];
  throw new JournalError('INVALID_IMAGE', 'Use an original PNG, JPEG or WebP image.');
}

export function createJournal({ url, key, fetcher = fetch }) {
  const headers = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
  async function api(path, options = {}) {
    const response = await fetcher(`${url}${path}`, { ...options, headers: { ...headers, ...options.headers } });
    const data = await response.json().catch(() => null);
    if (!response.ok) {
      if (data?.code === 'P0001' && typeof data.hint === 'string' && /^[A-Z_]+$/.test(data.hint)) {
        const error = new JournalError(data.hint, data.message, HTTP_BY_CODE[data.hint] || 422);
        try { if (data.details) error.details = JSON.parse(data.details); } catch {}
        throw error;
      }
      if (response.status === 409) throw new JournalError('ALREADY_EXISTS', 'This record already exists.', 409);
      if (response.status === 400 && ['23514','23503','23502'].includes(data?.code)) throw new JournalError('INVALID_RECORD', 'Check required trade fields, currency and strategy links.');
      throw new JournalError('BACKEND_ERROR', 'The journal could not complete the request. Retry reads; check record state before retrying writes.', 502);
    }
    return data;
  }
  // Every journal table access is scoped server-side. Callers never supply owner_id.
  const rows = (table, owner, filters = {}, options = {}) => {
    const query = new URLSearchParams({ select: '*', owner_id: `eq.${owner}`, ...filters });
    return api(`/rest/v1/${table}?${query}`, options);
  };
  const insert = (table, owner, data) => rows(table, owner, {}, { method: 'POST', headers: { Prefer: 'return=representation' }, body: JSON.stringify({ ...data, owner_id: owner }) });
  async function entry(owner, id) {
    const found = await rows('journal_entries', owner, { id: `eq.${id}`, limit: '1' });
    if (!found.length) throw new JournalError('NOT_FOUND', 'Journal entry not found.', 404);
    return found[0];
  }
  async function createOnce(table, owner, args) {
    function sameRequest(prior) {
      for (const [field, value] of Object.entries(args)) {
        const same = field === 'occurred_at' ? Date.parse(prior[field]) === Date.parse(value) : canonical(prior[field]) === canonical(value);
        if (!same) throw new JournalError('CONFLICT', 'This request ID was already used with different content. Reuse it only for an identical retry.', 409);
      }
      return prior;
    }
    const prior = await rows(table, owner, { client_request_id: `eq.${args.client_request_id}`, limit: '1' });
    if (prior.length) {
      if (table === 'journal_analyses' && prior[0].entry_id !== args.entry_id) throw new JournalError('CONFLICT', 'Request ID belongs to another entry.', 409);
      return sameRequest(prior[0]);
    }
    try { return (await insert(table, owner, args))[0]; }
    catch (error) {
      if (error.code !== 'ALREADY_EXISTS') throw error;
      const retry = await rows(table, owner, { client_request_id: `eq.${args.client_request_id}`, limit: '1' });
      if (!retry.length || (table === 'journal_analyses' && retry[0].entry_id !== args.entry_id)) throw error;
      return sameRequest(retry[0]);
    }
  }
  async function attach(owner, id, bytes, filename, caption = '', meta = {}) {
    await entry(owner, id);
    if (!bytes.length || bytes.length > 20971520) throw new JournalError('INVALID_IMAGE', 'Images must be between 1 byte and 20 MiB.');
    const [mime, ext] = imageType(bytes);
    const digest = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)), x => x.toString(16).padStart(2,'0')).join('');
    const path = `${owner}/${id}/${digest}.${ext}`;
    const receipt = (row, duplicate) => ({ ...row, receipt: { stored: true, private: true, attachment_id: row.id, entry_id: id, sha256: digest, byte_length: bytes.length, mime_type: mime, role: row.role || meta.role || 'original_chart', duplicate } });
    const prior = await rows('journal_attachments', owner, { entry_id: `eq.${id}`, object_path: `eq.${path}`, limit: '1' });
    if (prior.length) return receipt(prior[0], true);
    const upload = await fetcher(`${url}/storage/v1/object/journal-charts/${path}`, { method: 'POST', headers: { ...headers, 'Content-Type': mime, 'x-upsert': 'false' }, body: bytes });
    if (!upload.ok) {
      const data = await upload.json().catch(() => ({}));
      if (String(data.statusCode) !== '409' && data.error !== 'Duplicate') throw new JournalError('UPLOAD_FAILED', 'Screenshot upload failed.', 502);
    }
    const extra = Object.fromEntries(Object.entries({ role: meta.role, related_kind: meta.related_kind, related_id: meta.related_id, captured_at: meta.captured_at }).filter(([, v]) => v !== undefined));
    try { return receipt((await insert('journal_attachments', owner, { entry_id: id, object_path: path, filename, mime_type: mime, byte_size: bytes.length, caption, sha256: digest, upload_source: meta.upload_source || 'chatgpt_attachment', ...extra }))[0], false); }
    catch (error) {
      if (error.code !== 'ALREADY_EXISTS') throw error;
      const existing = await rows('journal_attachments', owner, { object_path: `eq.${path}`, limit: '1' });
      if (!existing.length) throw error;
      return receipt(existing[0], true);
    }
  }
  async function callV2(owner, name, args, origin) {
    if (name === 'get_strategy_template') return { template: args.template, ...TEMPLATES[args.template] };
    if (name === 'validate_chart_reconstruction') return validateChartSpec(args.spec);
    if (name === 'save_chart_reconstruction') {
      const check = validateChartSpec(args.spec);
      if (!check.valid) { const e = new JournalError('INVALID_RECONSTRUCTION', 'The chart reconstruction spec is invalid.'); e.details = check; throw e; }
    }
    const { request_id: requestKey = null, ...rest } = args;
    const result = await api('/rest/v1/rpc/journal_tool', { method: 'POST', body: JSON.stringify({ p_owner: owner, p_tool: name, p_args: rest, p_request_key: requestKey, p_actor: 'chatgpt' }) });
    if (name === 'get_journal_case' && result?.data?.attachments) {
      result.data.attachments = result.data.attachments.map(a => ({ ...a, image_url: `${origin}/image/${a.id}` }));
    }
    return result;
  }
  async function call(owner, name, args, origin) {
    validateTool(name, args);
    if (V2.has(name)) return callV2(owner, name, args, origin);
    if (['create_journal_entry', 'update_journal_entry'].includes(name)) {
      const supplied = name === 'create_journal_entry' ? args : args.changes;
      const legacy = LEGACY_TRADE_FIELDS.filter(f => f in supplied).concat(supplied.entry_kind === 'trade' || supplied.status === 'confirmed' ? ['entry_kind/status'] : []);
      if (legacy.length) throw new JournalError('USE_TRADE_TOOLS', `Trade facts (${legacy.join(', ')}) are recorded with confirm_execution, set_trade_facts and close_trade so every change is evented and validated.`);
    }
    if (name === 'get_connection_status') return { connected: true };
    if (name === 'create_journal_entry') return createOnce('journal_entries', owner, { ...args, source: 'chatgpt', status: 'draft' });
    if (name === 'update_journal_entry') {
      await entry(owner, args.entry_id);
      if (!Object.keys(args.changes).length) throw new JournalError('INVALID_ARGUMENTS', 'Provide at least one change.');
      const updated = await rows('journal_entries', owner, { id: `eq.${args.entry_id}`, revision: `eq.${args.expected_revision}` }, { method: 'PATCH', headers: { Prefer: 'return=representation' }, body: JSON.stringify(args.changes) });
      if (!updated.length) throw new JournalError('CONFLICT', 'Entry changed. Read its latest revision before updating.', 409);
      return updated[0];
    }
    if (name === 'list_journal_entries' || name === 'list_strategies') {
      const filters = { order: 'created_at.desc,id.desc', limit: String(args.limit || 20), offset: String(args.offset || 0) };
      for (const field of ['symbol','status','strategy_id']) if (args[field]) filters[field] = `eq.${args[field]}`;
      const items = await rows(name === 'list_strategies' ? 'journal_strategies' : 'journal_entries', owner, filters);
      const next = Number(filters.offset) + items.length;
      return { items, next_offset: items.length === Number(filters.limit) && next <= 10000 ? next : null };
    }
    if (name === 'get_journal_entry') {
      const record = await entry(owner, args.entry_id);
      const [attachments, analyses, strategy] = await Promise.all([
        rows('journal_attachments', owner, { entry_id: `eq.${args.entry_id}`, order: 'created_at.desc', limit: '100' }),
        rows('journal_analyses', owner, { entry_id: `eq.${args.entry_id}`, order: 'created_at.desc', limit: '100' }),
        record.strategy_id ? rows('journal_strategies', owner, { id: `eq.${record.strategy_id}`, limit: '1' }) : [],
      ]);
      return { entry: record, strategy: strategy[0] || null, analyses, history_limit: 100, attachments: attachments.map(a => ({ ...a, image_url: `${origin}/image/${a.id}` })) };
    }
    if (name === 'create_strategy') {
      const existing = await rows('journal_strategies', owner, { name: `eq.${args.name}`, version: `eq.${args.version}`, limit: '1' });
      if (existing.length) {
        if (canonical(existing[0].rules) !== canonical(args.rules || {}) || existing[0].description !== (args.description || '')) throw new JournalError('CONFLICT', 'That strategy version exists with different rules. Create a new version.', 409);
        return existing[0];
      }
      return (await insert('journal_strategies', owner, args))[0];
    }
    if (name === 'add_chart_analysis') { await entry(owner, args.entry_id); return createOnce('journal_analyses', owner, { ...args, source: 'chatgpt' }); }
    if (name === 'get_chart_upload_link') { await entry(owner, args.entry_id); return { upload_url: `${origin}/?entry=${args.entry_id}`, entry_id: args.entry_id }; }
    if (name === 'attach_chart_image') {
      let binary;
      try { binary = atob(args.image_base64); } catch { throw new JournalError('INVALID_IMAGE', 'Invalid base64 image.'); }
      if (binary.length > 5242880) throw new JournalError('INVALID_IMAGE', 'Use the upload page for images larger than 5 MiB.');
      return attach(owner, args.entry_id, Uint8Array.from(binary, c => c.charCodeAt(0)), args.filename, args.caption, { role: args.role, related_kind: args.related_kind, related_id: args.related_id, captured_at: args.captured_at });
    }
    if (name === 'get_dashboard_summary') {
      // Database aggregation avoids PostgREST row caps and preserves decimal precision.
      return api('/rest/v1/rpc/journal_gateway_summary', { method: 'POST', body: JSON.stringify({ p_owner_id: owner }) });
    }
    throw new JournalError('UNKNOWN_TOOL', 'Unknown journal tool');
  }
  return { api, rows, attach, call, entry };
}
