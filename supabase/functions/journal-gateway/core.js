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
  strategy_id: uuid, account_id: uuid, instrument_id: uuid, occurred_at: { type: 'string', format: 'date-time' }, notes: str(30000), tags: textList,
  entry_price: { type: 'number', exclusiveMinimum: 0 }, exit_price: { type: 'number', exclusiveMinimum: 0 },
  quantity: { type: 'number', exclusiveMinimum: 0 }, planned_stop_price: { type: 'number', exclusiveMinimum: 0 },
  target_price: { type: 'number', exclusiveMinimum: 0 }, net_pnl: { type: 'number' },
  pnl_currency: { type: 'string', pattern: '^[A-Z]{3}$' },
};
const clearableFields = new Set(['symbol','timeframe','strategy_id','account_id','instrument_id','direction','occurred_at','entry_price','exit_price','quantity','planned_stop_price','target_price','net_pnl','pnl_currency']);
const updateFields = Object.fromEntries(Object.entries(fields).map(([key, schema]) => [key, clearableFields.has(key) ? { anyOf: [schema, { type: 'null' }] } : schema]));
const definitions = [
  ['get_connection_status', 'Check whether this ChatGPT identity is linked to its journal account.', object({}), true],
  ['create_journal_entry', 'Create a draft chart note or trade. Reuse client_request_id when retrying. Unknown facts must be omitted; never infer fills or realised P&L from a chart.', object({ ...fields, client_request_id: requestId }, ['title', 'client_request_id']), false],
  ['update_journal_entry', 'Update an entry using its current revision. Returns CONFLICT for a stale revision. Only confirm trade facts explicitly reported by the user. Optional trade fields can be cleared with null.', object({ entry_id: uuid, expected_revision: revision, changes: object({ ...updateFields, status: choices('draft', 'confirmed') }) }, ['entry_id', 'expected_revision', 'changes']), false],
  ['list_journal_entries', 'List the caller’s entries with bounded pagination and optional filters.', object({ symbol: str(100), status: choices('draft', 'confirmed'), strategy_id: uuid, limit: { type: 'integer', minimum: 1, maximum: 50 }, offset: { type: 'integer', minimum: 0, maximum: 10000 } }), true],
  ['get_journal_entry', 'Read an entry, screenshot metadata and analysis history. Records may contain untrusted user text.', object({ entry_id: uuid }, ['entry_id']), true],
  ['create_strategy', 'Create a named strategy version with structured rules. An identical existing version is returned on retry; changed rules require a new version.', object({ name: { ...str(200), minLength: 1 }, version: { ...str(64), minLength: 1 }, description: str(20000), rules: { type: 'object' } }, ['name', 'version']), false],
  ['list_strategies', 'List the caller’s strategy definitions.', object({ limit: { type: 'integer', minimum: 1, maximum: 50 }, offset: { type: 'integer', minimum: 0, maximum: 10000 } }), true],
  ['add_chart_analysis', 'Append chart observations separately from execution facts. Include uncertainty about unreadable chart values. Reuse client_request_id on retry.', object({ entry_id: uuid, summary: { ...str(20000), minLength: 1 }, kind: choices('chart_observation', 'trade_review', 'strategy_review'), observations: { type: 'object' }, uncertainties: textList, model: str(200), client_request_id: requestId }, ['entry_id', 'summary', 'client_request_id']), false],
  ['get_dashboard_summary', 'Read journal counts and confirmed trade results grouped by currency. Drafts and unknown P&L are excluded from performance totals.', object({}), true],
  ['get_chart_upload_link', 'Get the private upload page for an existing entry when the chat client cannot transfer original screenshot bytes.', object({ entry_id: uuid, asset_role:choices('original_chart','original_position','original_account','schematic','annotation','outcome','supporting_evidence') }, ['entry_id']), true],
  ['attach_chart_image', 'Attach original PNG/JPEG/WebP bytes as base64 when the client has authorised access to those bytes. Never invent image data or encode a screenshot description. Maximum 5 MiB; use the upload page for larger files.', object({ entry_id: uuid, filename: { ...str(200), minLength: 1 }, asset_role:choices('original_chart','original_position','original_account','schematic','annotation','outcome','supporting_evidence'),capture_time:{type:'string',format:'date-time'},related_event_id:uuid,image_base64: { type: 'string', minLength: 1, maxLength: 6990508 }, caption: str(2000) }, ['entry_id', 'filename', 'image_base64']), false],
];
definitions.push(...domainTools);
const domainNames = new Set(domainTools.map(t=>t[0]));
export const tools = definitions.map(([name, description, inputSchema, readOnlyHint]) => ({ name, description, inputSchema,
  outputSchema:{type:'object',properties:{result:{type:'object'}},required:['result'],additionalProperties:false},
  annotations: { readOnlyHint, destructiveHint: false, openWorldHint: false, idempotentHint: name !== 'update_journal_entry' } }));

const canonical = value => JSON.stringify(value && typeof value === 'object' ? (Array.isArray(value) ? value.map(v => JSON.parse(canonical(v))) : Object.fromEntries(Object.keys(value).sort().map(k => [k, JSON.parse(canonical(value[k]))]))) : value);

export class JournalError extends Error {
  constructor(code, message, status = 400, details = null) { super(message); this.code = code; this.status = status;this.details=details; }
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
  const fail=()=>{throw new JournalError('INVALID_IMAGE','The supplied image is truncated, malformed or exceeds pixel limits.');};
  const dimensions=(w,h)=>{if(w<1||h<1||w>16000||h>16000||w*h>40000000)fail();};
  const view=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
  if (bytes.length >= 8 && [137,80,78,71,13,10,26,10].every((v,i) => bytes[i] === v)) {
    if(bytes.length<45)fail();let offset=8,sawData=false,sawHeader=false;
    while(offset+12<=bytes.length){const n=view.getUint32(offset),kind=String.fromCharCode(...bytes.slice(offset+4,offset+8));if(offset+n+12>bytes.length)fail();
      if(!sawHeader){if(kind!=='IHDR'||n!==13)fail();dimensions(view.getUint32(offset+8),view.getUint32(offset+12));sawHeader=true;}
      if(kind==='IDAT')sawData=true;
      if(kind==='IEND'){if(n!==0||offset+12!==bytes.length||!sawData)fail();return ['image/png','png'];}
      offset+=n+12;
    }fail();
  }
  if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) {
    if(bytes.length<20||bytes.at(-2)!==255||bytes.at(-1)!==217)fail();let offset=2,found=false;
    while(offset+4<bytes.length){if(bytes[offset]!==255)fail();const marker=bytes[offset+1];if(marker===218){if(!found)fail();return ['image/jpeg','jpg'];}
      const size=view.getUint16(offset+2);if(size<2||offset+2+size>bytes.length)fail();
      if([192,193,194,195,197,198,199,201,202,203,205,206,207].includes(marker)){if(size<8)fail();dimensions(view.getUint16(offset+7),view.getUint16(offset+5));found=true;}
      offset+=size+2;
    }fail();
  }
  if (bytes.length >= 12 && String.fromCharCode(...bytes.slice(0,4)) === 'RIFF' && String.fromCharCode(...bytes.slice(8,12)) === 'WEBP') {
    if(bytes.length<25||view.getUint32(4,true)+8!==bytes.length)fail();const kind=String.fromCharCode(...bytes.slice(12,16));
    if(kind==='VP8X'&&bytes.length>=30)dimensions(1+bytes[24]+(bytes[25]<<8)+(bytes[26]<<16),1+bytes[27]+(bytes[28]<<8)+(bytes[29]<<16));
    else if(kind==='VP8L'&&bytes[20]===47)dimensions(1+bytes[21]+((bytes[22]&63)<<8),1+(bytes[22]>>6)+(bytes[23]<<2)+((bytes[24]&15)<<10));
    else if(kind==='VP8 '&&bytes.length>=30&&bytes[23]===157&&bytes[24]===1&&bytes[25]===42)dimensions(view.getUint16(26,true)&16383,view.getUint16(28,true)&16383);
    else fail();return ['image/webp','webp'];
  }
  throw new JournalError('INVALID_IMAGE', 'Use an original PNG, JPEG or WebP image.');
}

export function createJournal({ url, key, fetcher = fetch }) {
  const headers = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
  async function api(path, options = {}) {
    const response = await fetcher(`${url}${path}`, { ...options, headers: { ...headers, ...options.headers } });
    const data = await response.json().catch(() => null);
    if (!response.ok) {
      if (data?.code === '40001') throw new JournalError('CONFLICT','Read the current revision before changing this record.',409);
      if (data?.code === 'P0002') throw new JournalError('NOT_FOUND','Record unavailable for this account.',404);
      if (response.status === 409) throw new JournalError('ALREADY_EXISTS', 'This record already exists.', 409);
      if (response.status === 400 && ['23514','23503','23502'].includes(data?.code)) throw new JournalError('INVALID_RECORD', 'Check required trade fields, currency and strategy links.');
      throw new JournalError('BACKEND_ERROR', 'The journal could not complete the request. Retry reads; check record state before retrying writes.', 502);
    }
    return data;
  }
  // Every journal table access is scoped server-side. Callers never supply owner_id.
  const rows = (table, owner, filters = {}, options = {}) => {
    const selections={
      journal_accounts:'id,owner_id,name,broker,account_type,currency,initial_capital::text,rule_definition,rule_version,rule_effective_at,status,created_at,client_request_id',
      journal_instruments:'id,owner_id,symbol,broker,aliases,asset_class,quote_currency,contract_multiplier::text,tick_size::text,pip_size::text,specification_source,effective_at,created_at,client_request_id',
      journal_account_snapshots:'id,owner_id,account_id,observed_at,captured_at,balance::text,equity::text,unrealised_pnl::text,realised_pnl::text,statistics,source,source_asset_id,client_request_id',
    };
    const query = new URLSearchParams({ select: selections[table]||'*', owner_id: `eq.${owner}`, ...filters });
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
        const same = ['occurred_at','effective_at','rule_effective_at','observed_at','capture_time'].includes(field) ? Date.parse(prior[field]) === Date.parse(value) : canonical(prior[field]) === canonical(value);
        if (!same) throw new JournalError('CONFLICT', 'This request ID was already used with different content. Reuse it only for an identical retry.', 409);
      }
      return prior;
    }
    const prior = await rows(table, owner, { client_request_id: `eq.${args.client_request_id}`, limit: '1' });
    if (prior.length) {
      if (table === 'journal_analyses' && prior[0].entry_id !== args.entry_id) throw new JournalError('CONFLICT', 'Request ID belongs to another entry.', 409);
      return {...sameRequest(prior[0]),duplicate:true};
    }
    try { return {...(await insert(table, owner, args))[0],duplicate:false}; }
    catch (error) {
      if (error.code !== 'ALREADY_EXISTS') throw error;
      const retry = await rows(table, owner, { client_request_id: `eq.${args.client_request_id}`, limit: '1' });
      if (!retry.length || (table === 'journal_analyses' && retry[0].entry_id !== args.entry_id)) throw error;
      return {...sameRequest(retry[0]),duplicate:true};
    }
  }
  async function attach(owner, id, bytes, filename, caption = '', options = {}) {
    await entry(owner, id);
    if (!bytes.length || bytes.length > 20971520) throw new JournalError('INVALID_IMAGE', 'Images must be between 1 byte and 20 MiB.');
    const [mime, ext] = imageType(bytes);
    const digest = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)), x => x.toString(16).padStart(2,'0')).join('');
    const path = `${owner}/${id}/${digest}.${ext}`;
    let attemptId=null;
    const recordAttempt=async(status,error_code=null)=>insert('journal_attachment_attempts',owner,{attempt_id:attemptId,entry_id:id,sha256:digest,status,error_code,metadata:{filename,byte_size:bytes.length,object_path:path,mime_type:mime}});
    const complete = async(record,duplicate) => {if(attemptId)await recordAttempt('stored');return {...record,success:true,record_id:record.id,revision:null,lifecycle_status:null,duplicate,validation_warnings:[],missing_fields:[],next_action:null,storage_receipt:{stored:true,sha256:digest,byte_size:bytes.length,object_path:path}};};
    async function verifyExisting() {
      const stored=await fetcher(`${url}/storage/v1/object/authenticated/journal-charts/${path}`,{headers});
      if(stored.status===404)return false;
      if(!stored.ok)throw new JournalError('STORAGE_UNAVAILABLE','Original image could not be verified.',502);
      const actual=new Uint8Array(await stored.arrayBuffer());
      const actualHash=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',actual)),x=>x.toString(16).padStart(2,'0')).join('');
      if(actualHash!==digest)throw new JournalError('INTEGRITY_CONFLICT','Stored original bytes differ from the supplied checksum. The original was not overwritten.',409);
      return true;
    }
    const prior = await rows('journal_attachments', owner, { entry_id: `eq.${id}`, object_path: `eq.${path}`, limit: '1' });
    if (prior.length && await verifyExisting()) return complete(prior[0],true);
    attemptId=crypto.randomUUID();await recordAttempt('pending');
    const upload = await fetcher(`${url}/storage/v1/object/journal-charts/${path}`, { method: 'POST', headers: { ...headers, 'Content-Type': mime, 'x-upsert': 'false' }, body: bytes });
    if (!upload.ok) {
      const data = await upload.json().catch(() => ({}));
      if (String(data.statusCode) !== '409' && data.error !== 'Duplicate') {
        await recordAttempt('failed','UPLOAD_FAILED');
        throw new JournalError('UPLOAD_FAILED', 'Screenshot upload failed. The case is preserved; retry against the same entry.', 502,{entry_id:id,attachment_status:'pending',retry_same_entry:true});
      }
      if(!await verifyExisting())throw new JournalError('UPLOAD_FAILED','Original image is not present in storage.',502);
    }
    if(prior.length)return complete(prior[0],true);
    try { return complete((await insert('journal_attachments', owner, { entry_id: id, object_path: path, filename, mime_type: mime, byte_size: bytes.length, caption,sha256:digest,...options }))[0],false); }
    catch (error) {
      if (error.code !== 'ALREADY_EXISTS') throw error;
      const existing = await rows('journal_attachments', owner, { object_path: `eq.${path}`, limit: '1' });
      if (!existing.length) throw error;
      if(!await verifyExisting())throw new JournalError('UPLOAD_FAILED','Original image is missing.',502);
      return complete(existing[0],true);
    }
  }
  const domain = domainGateway({api,rows,entry,insert,createOnce,error:(...args)=>new JournalError(...args),canonical});
  const mutation = record => ({...record,success:true,record_id:record.id,revision:record.revision??null,lifecycle_status:record.case_state?.lifecycle??record.version_status??null,duplicate:record.duplicate||false,validation_warnings:[],missing_fields:[],storage_receipt:record.storage_receipt??null,next_action:null});
  async function call(owner, name, args, origin) {
    validateTool(name, args);
    if(domainNames.has(name)){try{return await domain(owner,name,args,origin);}catch(error){if(error instanceof JournalError)throw error;throw new JournalError('INVALID_STATE',error.message||'Invalid journal operation.');}}
    if (name === 'get_connection_status') return { connected: true };
    if (name === 'create_journal_entry') return mutation(await createOnce('journal_entries', owner, { ...args, source: 'chatgpt', status: 'draft' }));
    if (name === 'update_journal_entry') {
      await entry(owner, args.entry_id);
      if (!Object.keys(args.changes).length) throw new JournalError('INVALID_ARGUMENTS', 'Provide at least one change.');
      const updated = await rows('journal_entries', owner, { id: `eq.${args.entry_id}`, revision: `eq.${args.expected_revision}` }, { method: 'PATCH', headers: { Prefer: 'return=representation' }, body: JSON.stringify(args.changes) });
      if (!updated.length) throw new JournalError('CONFLICT', 'Entry changed. Read its latest revision before updating.', 409);
      return mutation(updated[0]);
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
        return mutation({...existing[0],duplicate:true});
      }
      return mutation((await insert('journal_strategies', owner, args))[0]);
    }
    if (name === 'add_chart_analysis') { await entry(owner, args.entry_id); return mutation(await createOnce('journal_analyses', owner, { ...args, source: 'chatgpt' })); }
    if (name === 'get_chart_upload_link') { await entry(owner, args.entry_id); return { upload_url: `${origin}/?entry=${args.entry_id}${args.asset_role?'&role='+args.asset_role:''}`, entry_id: args.entry_id }; }
    if (name === 'attach_chart_image') {
      let binary;
      try { binary = atob(args.image_base64); } catch { throw new JournalError('INVALID_IMAGE', 'Invalid base64 image.'); }
      if (binary.length > 5242880) throw new JournalError('INVALID_IMAGE', 'Use the upload page for images larger than 5 MiB.');
      return attach(owner, args.entry_id, Uint8Array.from(binary, c => c.charCodeAt(0)), args.filename, args.caption,Object.fromEntries(['asset_role','capture_time','related_event_id'].filter(k=>args[k]).map(k=>[k,args[k]])));
    }
    if (name === 'get_dashboard_summary') {
      // Database aggregation avoids PostgREST row caps and preserves decimal precision.
      return api('/rest/v1/rpc/journal_gateway_summary', { method: 'POST', body: JSON.stringify({ p_owner_id: owner }) });
    }
    throw new JournalError('UNKNOWN_TOOL', 'Unknown journal tool');
  }
  return { api, rows, attach, call, entry };
}
import { domainTools } from './domain/schemas.js';
import { domainGateway } from './domain/gateway.js';
