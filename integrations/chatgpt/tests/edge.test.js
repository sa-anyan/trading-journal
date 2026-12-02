import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
const owner='00000000-0000-4000-8000-000000000001';
const bridge='synthetic-bridge-test-credential';
let handler,route;
const originalFetch=globalThis.fetch;
const originalDeno=globalThis.Deno;
globalThis.Deno={env:{get:name=>name==='SUPABASE_URL'?'https://backend.invalid':'synthetic-service-key'},serve:fn=>{handler=fn;}};
globalThis.fetch=(...args)=>route(...args);
await import('../.test-artifacts/edge.mjs');
const response=(data,status=200)=>new Response(JSON.stringify(data),{status,headers:{'Content-Type':'application/json'}});
function mock({valid=true,limited=false,linked=true}={}){
 const calls=[];
 route=async(url,options={})=>{
  calls.push({url:String(url),options});
  if(String(url).includes('journal_gateway_config'))return response([{key_sha256:createHash('sha256').update(bridge).digest('hex')}]);
  if(String(url).endsWith('/auth/v1/user'))return valid?response({id:owner,email_confirmed_at:'2026-01-01T00:00:00Z'}):response({},401);
  if(String(url).includes('journal_take_rate_limit'))return response(!limited);
  if(String(url).includes('journal_chatgpt_links'))return response(linked?[{owner_id:owner}]:[]);
  if(String(url).includes('journal_preferences'))return response([]);
  if(String(url).includes('journal_entries'))return response([]);
  throw Error('Unexpected test network request '+url);
 };
 return calls;
}
const request=(name,args={},extra={})=>new Request('https://backend.invalid/functions/v1/journal-gateway/call',{method:'POST',headers:{Authorization:'Bearer synthetic-user-jwt','Content-Type':'application/json'},body:JSON.stringify({name,arguments:args,origin:'https://trading-journal-tools.saanyan002.chatgpt.site',...extra})});
test('native Supabase identity is verified server-side; forged platform identity is ignored',async()=>{
 const calls=mock();const r=await handler(request('get_authorised_profile',{}, {subject:'forged-other-user',email:'other@example.invalid'}));
 assert.equal(r.status,200);assert.equal((await r.json()).result.owner_id,owner);
 const preferences=calls.find(c=>c.url.includes('journal_preferences'));assert.equal(new URL(preferences.url).searchParams.get('owner_id'),`eq.${owner}`);
 assert.equal(new URL(calls.find(c=>c.url.includes('journal_chatgpt_links')).url).searchParams.get('owner_id'),`eq.${owner}`);
});
test('invalid native token cannot use any journal operation',async()=>{
 const calls=mock({valid:false});const r=await handler(request('get_connection_status'));
 assert.equal(r.status,401);assert.equal(calls.some(c=>c.url.includes('journal_entries')),false);
});
test('verified but unlinked accounts cannot allocate or read journal resources',async()=>{
 const calls=mock({linked:false});const r=await handler(request('get_authorised_profile'));
 assert.equal(r.status,403);assert.equal((await r.json()).error.code,'ACCOUNT_NOT_LINKED');
 assert.equal(calls.some(c=>c.url.includes('journal_preferences')),false);
});
test('native identity cannot relink a different ChatGPT subject',async()=>{
 mock();const r=await handler(new Request('https://backend.invalid/functions/v1/journal-gateway/link',{method:'POST',headers:{Authorization:'Bearer synthetic-user-jwt'},body:JSON.stringify({subject:'forged',login_email:'other@example.invalid',password:'not-a-real-password'})}));
 assert.equal(r.status,403);
});
test('rate limits are enforced after authenticated ownership resolution',async()=>{
 const calls=mock({limited:true});const r=await handler(request('get_connection_status'));
 assert.equal(r.status,429);const q=calls.find(c=>c.url.includes('journal_take_rate_limit'));assert.equal(JSON.parse(q.options.body).p_owner_id,owner);
});
test('private asset access cannot read another owner’s metadata',async()=>{
 const calls=mock();route=async(url,options={})=>{
  calls.push({url:String(url),options});
  if(String(url).includes('journal_gateway_config'))return response([{key_sha256:'not-matching'}]);
  if(String(url).endsWith('/auth/v1/user'))return response({id:owner,email_confirmed_at:'2026-01-01T00:00:00Z'});
  if(String(url).includes('journal_take_rate_limit'))return response(true);
  if(String(url).includes('journal_chatgpt_links'))return response([{owner_id:owner}]);
  if(String(url).includes('journal_attachments'))return response([]);
  throw Error('Private storage must not be contacted');
 };
 const r=await handler(new Request('https://backend.invalid/functions/v1/journal-gateway/image',{method:'POST',headers:{Authorization:'Bearer synthetic-user-jwt'},body:JSON.stringify({attachment_id:'00000000-0000-4000-8000-000000000020'})}));
 assert.equal(r.status,404);assert.equal(new URL(calls.find(c=>c.url.includes('journal_attachments')).url).searchParams.get('owner_id'),`eq.${owner}`);
});
test.after(()=>{globalThis.fetch=originalFetch;globalThis.Deno=originalDeno;});
