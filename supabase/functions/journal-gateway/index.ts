import { createJournal, JournalError, validate, validateTool } from './core.js';

const url = Deno.env.get('SUPABASE_URL')!;
const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const journal = createJournal({ url, key });
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'private, no-store' } });
const sha256 = async (value: string) => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))), b => b.toString(16).padStart(2, '0')).join('');
const adminHeaders = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
async function readBounded(request: Request, max: number) {
  const reader = request.body?.getReader();
  if (!reader) throw new JournalError('INVALID_ARGUMENTS', 'Request body is required.');
  const chunks: Uint8Array[] = []; let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) { await reader.cancel(); throw new JournalError('REQUEST_TOO_LARGE', 'Request is too large.', 413); }
    chunks.push(value);
  }
  const result = new Uint8Array(size); let offset = 0;
  for (const chunk of chunks) { result.set(chunk, offset); offset += chunk.length; }
  return result;
}
async function linkedOwner(subject: string, verifiedEmail: string) {
  const subjectHash = await sha256(subject);
  const links = await journal.api(`/rest/v1/journal_chatgpt_links?chatgpt_subject=eq.${subjectHash}&select=owner_id&limit=1`);
  if (links.length) {
    const response = await fetch(`${url}/auth/v1/admin/users/${links[0].owner_id}`, { headers: adminHeaders });
    const user = await response.json();
    if (!response.ok || user.deleted_at || (user.banned_until && Date.parse(user.banned_until) > Date.now())) throw new JournalError('ACCOUNT_UNAVAILABLE', 'Journal account is unavailable.', 403);
    return links[0].owner_id;
  }
  if (verifiedEmail) {
    // Match verified identities only; no account is created and no email is caller-selected.
    for (let page = 1; page <= 10; page++) {
      const response = await fetch(`${url}/auth/v1/admin/users?page=${page}&per_page=100`, { headers: adminHeaders });
      if (!response.ok) throw new JournalError('BACKEND_ERROR', 'Could not verify the journal account.', 502);
      const users = (await response.json()).users || [];
      const user = users.find((u: any) => u.email_confirmed_at && !u.deleted_at && !(u.banned_until && Date.parse(u.banned_until) > Date.now()) && u.email?.toLowerCase() === verifiedEmail.toLowerCase());
      if (user) { await saveLink(subjectHash, user.id); return user.id; }
      if (users.length < 100) break;
    }
  }
  throw new JournalError('ACCOUNT_NOT_LINKED', 'Open the private journal tools page and link your existing journal account.', 403);
}
async function saveLink(subjectHash: string, owner: string) {
  // An existing association may only be changed through an explicit sign-in form.
  await journal.api('/rest/v1/journal_chatgpt_links?on_conflict=chatgpt_subject', { method: 'POST', headers: { Prefer: 'resolution=merge-duplicates' }, body: JSON.stringify({ chatgpt_subject: subjectHash, owner_id: owner }) });
}
Deno.serve(async request => {
  try {
    if (request.method !== 'POST') return json({ error: 'METHOD_NOT_ALLOWED' }, 405);
    const token = request.headers.get('Authorization')?.match(/^Bearer (.+)$/)?.[1];
    if (!token || token.length > 12000) return json({ error: 'UNAUTHORISED' }, 401);
    const config = await journal.api('/rest/v1/journal_gateway_config?id=eq.1&select=key_sha256&limit=1');
    const isBridge = config[0]?.key_sha256 === await sha256(token);
    let nativeOwner: string | null = null;
    if (!isBridge) {
      const response = await fetch(`${url}/auth/v1/user`, {headers:{apikey:key,Authorization:`Bearer ${token}`}});
      const user = await response.json().catch(()=>null);
      if(!response.ok||!user?.id||!user.email_confirmed_at)return json({error:'UNAUTHORISED'},401);
      const membership=await journal.api(`/rest/v1/journal_chatgpt_links?owner_id=eq.${user.id}&select=owner_id&limit=1`);
      if(!membership.length)throw new JournalError('ACCOUNT_NOT_LINKED','Link this journal account through the private connection page before using tools.',403);
      nativeOwner=user.id;
    }
    const requestUrl = new URL(request.url);
    const path = requestUrl.pathname.split('/').pop();
    if (path === 'upload') {
      const subject = request.headers.get('X-Journal-Subject');
      if(isBridge)validate({ type: 'string', minLength: 1, maxLength: 300 }, subject, 'subject');
      const id = requestUrl.searchParams.get('entry');
      const asset_role = requestUrl.searchParams.get('role') || 'original_chart';
      validateTool('get_chart_upload_link', { entry_id: id, asset_role });
      const filename = requestUrl.searchParams.get('filename') || 'chart.png';
      validate({ type: 'string', minLength: 1, maxLength: 200 }, filename, 'filename');
      const owner = nativeOwner || await linkedOwner(subject!, request.headers.get('X-Journal-Email') || '');
      if(!await journal.api('/rest/v1/rpc/journal_take_rate_limit',{method:'POST',body:JSON.stringify({p_owner_id:owner})}))throw new JournalError('RATE_LIMITED','Wait a minute before making more journal requests.',429);
      // Check ownership before accepting a large upload.
      await journal.entry(owner, id);
      return json({ result: await journal.attach(owner, id, await readBounded(request, 20971520), filename, '', { asset_role }) });
    }
    if (Number(request.headers.get('content-length') || 0) > 29000000) return json({ error: 'REQUEST_TOO_LARGE' }, 413);
    const body = new TextDecoder().decode(await readBounded(request, 7100000));
    let data;
    try { data = JSON.parse(body); } catch { throw new JournalError('INVALID_ARGUMENTS', 'Invalid request JSON.'); }
    if(isBridge)validate({ type: 'string', minLength: 1, maxLength: 300 }, data.subject, 'subject');
    if (path === 'link') {
      if(!isBridge)throw new JournalError('UNAUTHORISED','Account linking requires the private ChatGPT site.',403);
      validate({ type: 'string', minLength: 1, maxLength: 320 }, data.login_email, 'login_email');
      validate({ type: 'string', minLength: 1, maxLength: 1000 }, data.password, 'password');
      const response = await fetch(`${url}/auth/v1/token?grant_type=password`, { method: 'POST', headers: adminHeaders, body: JSON.stringify({ email: data.login_email, password: data.password }) });
      const session = await response.json();
      if (!response.ok || !session.user?.email_confirmed_at) throw new JournalError('SIGN_IN_FAILED', 'Could not link this journal account. Check your email and password.', 403);
      await saveLink(await sha256(data.subject), session.user.id);
      await fetch(`${url}/auth/v1/logout?scope=local`, { method: 'POST', headers: { apikey: key, Authorization: `Bearer ${session.access_token}` } }).catch(() => {});
      // Do not retain or return user passwords or access/refresh tokens.
      return json({ connected: true });
    }
    const owner = nativeOwner || await linkedOwner(data.subject, typeof data.email === 'string' ? data.email : '');
    if(!await journal.api('/rest/v1/rpc/journal_take_rate_limit',{method:'POST',body:JSON.stringify({p_owner_id:owner})}))throw new JournalError('RATE_LIMITED','Wait a minute before making more journal requests.',429);
    if (path === 'image') {
      validate({ type: 'string', pattern: '^[0-9a-fA-F-]{36}$' }, data.attachment_id, 'attachment_id');
      const items = await journal.rows('journal_attachments', owner, { id: `eq.${data.attachment_id}`, limit: '1' });
      if (!items.length) throw new JournalError('NOT_FOUND', 'Screenshot not found.', 404);
      const signed = await journal.api(`/storage/v1/object/sign/journal-charts/${items[0].object_path}`, { method: 'POST', body: JSON.stringify({ expiresIn: 60 }) });
      return json({ url: `${url}/storage/v1${signed.signedURL}`, mime_type: items[0].mime_type });
    }
    if (path !== 'call') throw new JournalError('NOT_FOUND', 'Unknown gateway route.', 404);
    validateTool(data.name, data.arguments);
    // Origin is fixed by the trusted Site, never supplied as an MCP tool argument.
    if (data.origin !== 'https://trading-journal-tools.saanyan002.chatgpt.site') throw new JournalError('UNAUTHORISED', 'Invalid journal site.', 403);
    return json({ result: await journal.call(owner, data.name, data.arguments, data.origin) });
  } catch (error) {
    if (error instanceof JournalError) return json({ error: { code: error.code, message: error.message,details:error.details } }, error.status);
    return json({ error: { code: 'INTERNAL_ERROR', message: 'Journal service is temporarily unavailable.' } }, 500);
  }
});
