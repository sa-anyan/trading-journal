// Disposable public diagnostic only. No credentials, database, storage or journal imports.
import {createProbe} from './probe.mjs';
import widget from './widget.html';
import testImage from './fixtures/tj-host-test.png';
import manifest from './fixtures/manifest.json';
const rpc=createProbe(widget);
const safe={'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'};
const json=(value,status=200)=>new Response(JSON.stringify(value),{status,headers:{...safe,'Content-Type':'application/json'}});
export default {async fetch(request){
 const path=new URL(request.url).pathname;
 if(path==='/'&&request.method==='GET')return new Response(widget,{headers:{...safe,'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"}});
 if(path==='/health'&&request.method==='GET')return json({status:'ready',purpose:'temporary development spike',database_access:false,journal_writes:false});
 if(path==='/test-image.json'&&request.method==='GET')return json(manifest);
 if(path==='/test-image.png'&&['GET','HEAD'].includes(request.method))return new Response(request.method==='HEAD'?null:testImage,{headers:{...safe,'Content-Type':'image/png','Content-Length':String(testImage.length),'Content-Disposition':'attachment; filename="tj-host-test.png"'}});
 // /test-mcp offers the same public no-auth diagnostic if the platform reserves /mcp.
 if(!['/mcp','/test-mcp'].includes(path))return json({error:'NOT_FOUND'},404);
 if(request.method!=='POST')return new Response(null,{status:405,headers:{...safe,Allow:'POST'}});
 try{
  if(Number(request.headers.get('content-length')||0)>65536)return json({error:'REQUEST_TOO_LARGE'},413);
  const reader=request.body?.getReader();if(!reader)return json({error:'MISSING_BODY'},400);
  const chunks=[];let size=0;while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>65536){await reader.cancel();return json({error:'REQUEST_TOO_LARGE'},413);}chunks.push(value);}
  const bytes=new Uint8Array(size);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length;}
  const result=await rpc(JSON.parse(new TextDecoder().decode(bytes)));
  return result?json(result):new Response(null,{status:202,headers:safe});
 }catch{return json({error:'INVALID_REQUEST'},400);}
}};
