import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {rpc,MIME,RESOURCE} from './server.mjs';
const call=(method,params={})=>rpc({jsonrpc:'2.0',id:1,method,params});
test('one diagnostic tool references the exact skybridge resource and is read only',async()=>{const r=await call('tools/list');assert.equal(r.result.tools.length,1);const t=r.result.tools[0];assert.equal(t.annotations.readOnlyHint,true);assert.equal(t._meta['openai/outputTemplate'],RESOURCE);assert.equal(t._meta['openai/widgetAccessible'],true);assert.deepEqual(t._meta['openai/fileParams'],['image']);});
test('widget resource includes actual callTool and has no fake success bridge',async()=>{const r=await call('resources/read',{uri:RESOURCE});const resource=r.result.contents[0];assert.equal(resource.mimeType,MIME);assert.match(resource.text,/window.openai.callTool\('tj_spike'/);assert.match(resource.text,/Host bridge unavailable/);assert.doesNotMatch(resource.text,/window.openai\s*=/);});
test('callback echoes exact nonce but cannot claim host evidence on the server',async()=>{const r=await call('tools/call',{name:'tj_spike',arguments:{action:'callback',nonce:'diagnostic-123'}});assert.deepEqual(r.result.structuredContent,{callback_confirmed:true,nonce:'diagnostic-123',journal_saved:false});});
test('missing chat image is reported as missing without fabricated bytes',async()=>{const r=await call('tools/call',{name:'tj_spike',arguments:{action:'image_probe'}});assert.equal(r.result.structuredContent.original_bytes_verified,false);assert.equal(r.result.structuredContent.image_received,false);});
test('image receipt hashes bounded downloaded bytes; a mocked URL is not host proof',async()=>{const bytes=new TextEncoder().encode('synthetic transport fixture, not a chart');const expected=createHash('sha256').update(bytes).digest('hex');let seen;const r=await rpc({jsonrpc:'2.0',id:1,method:'tools/call',params:{name:'tj_spike',arguments:{action:'image_probe',image:{download_url:'https://files.oaiusercontent.com/synthetic-test',file_id:'synthetic'},expected_sha256:expected}}},{fetcher:async(url,opts)=>{seen=opts;return new Response(bytes);}});assert.equal(r.result.structuredContent.sha256,expected);assert.equal(r.result.structuredContent.original_bytes_verified,true);assert.equal(r.result.structuredContent.journal_saved,false);assert.equal(seen.redirect,'error');});
test('untrusted file URLs fail before any network call',async()=>{let fetches=0;const r=await rpc({jsonrpc:'2.0',id:1,method:'tools/call',params:{name:'tj_spike',arguments:{action:'image_probe',image:{download_url:'http://127.0.0.1:5432',file_id:'bad'}}}},{fetcher:async()=>{fetches++;throw Error('must not fetch');}});assert.equal(r.result.isError,true);assert.equal(fetches,0);});
test('invalid callback and unknown tool return errors without writes',async()=>{assert.equal((await call('tools/call',{name:'tj_spike',arguments:{action:'callback'}})).result.isError,true);assert.equal((await call('tools/call',{name:'save_trade',arguments:{}})).result.isError,true);});

// These transport checks remain development-server checks, never ChatGPT proof.
import {start} from './server.mjs';
import {once} from 'node:events';
import {readFile} from 'node:fs/promises';
test('public diagnostic image is exact and health endpoint discloses no journal writes',async()=>{
 const server=start(0);await once(server,'listening');
 const base='http://127.0.0.1:'+server.address().port;
 try{
  const manifest=await (await fetch(base+'/test-image.json')).json();
  const response=await fetch(base+'/test-image.png');assert.equal(response.headers.get('content-type'),'image/png');
  const bytes=Buffer.from(await response.arrayBuffer());assert.equal(bytes.length,4243);assert.equal(bytes.length,manifest.byte_size);assert.equal(createHash('sha256').update(bytes).digest('hex'),manifest.sha256);
  assert.deepEqual(bytes,await readFile(new URL('./fixtures/tj-host-test.png',import.meta.url)));
  const health=await (await fetch(base+'/health')).json();assert.equal(health.journal_writes,false);assert.equal(health.database_access,false);
  const result=await (await fetch(base+'/mcp',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({jsonrpc:'2.0',id:3,method:'tools/call',params:{name:'tj_spike',arguments:{action:'callback',nonce:'http-fixture'}}})})).json();assert.equal(result.result.structuredContent.nonce,'http-fixture');
 }finally{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));}
});
