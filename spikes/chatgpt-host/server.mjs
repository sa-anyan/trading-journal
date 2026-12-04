// Isolated development spike. No database, bridge secret or product imports.
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {createProbe,RESOURCE,MIME} from './probe.mjs';
export {RESOURCE,MIME} from './probe.mjs';
import {fileURLToPath} from 'node:url';

const widget=await readFile(new URL('./widget.html',import.meta.url),'utf8');
const testImage=await readFile(new URL('./fixtures/tj-host-test.png',import.meta.url));
const testManifest=JSON.parse(await readFile(new URL('./fixtures/manifest.json',import.meta.url),'utf8'));
if(createHash('sha256').update(testImage).digest('hex')!==testManifest.sha256||testImage.length!==testManifest.byte_size)throw Error('Diagnostic fixture integrity check failed');
export const rpc=createProbe(widget);
export function start(port=3000){
 const server=createServer(async(req,res)=>{
  const headers={'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'};
  if(req.url==='/test-image.png'&&['GET','HEAD'].includes(req.method)){res.writeHead(200,{...headers,'Content-Type':'image/png','Content-Length':testImage.length,'Content-Disposition':'attachment; filename="tj-host-test.png"'});res.end(req.method==='HEAD'?undefined:testImage);return;}
  if(req.url==='/test-image.json'&&req.method==='GET'){res.writeHead(200,{...headers,'Content-Type':'application/json'});res.end(JSON.stringify(testManifest));return;}
  if(req.url==='/health'&&req.method==='GET'){res.writeHead(200,{...headers,'Content-Type':'application/json'});res.end(JSON.stringify({status:'ready',purpose:'temporary development spike',database_access:false,journal_writes:false}));return;}
  if(req.url==='/'&&req.method==='GET'){res.writeHead(200,{...headers,'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'"});res.end(widget);return;}
  if(req.url!=='/mcp'||req.method!=='POST'){res.writeHead(404,headers);res.end();return;}
  try{let size=0;const chunks=[];for await(const chunk of req){size+=chunk.length;if(size>65536){res.writeHead(413,headers);res.end();return;}chunks.push(chunk);}const response=await rpc(JSON.parse(Buffer.concat(chunks).toString('utf8')));res.writeHead(response?200:202,{...headers,'Content-Type':'application/json'});res.end(response?JSON.stringify(response):undefined);}catch{res.writeHead(400,{...headers,'Content-Type':'application/json'});res.end(JSON.stringify({error:'Invalid JSON request'}));}
 });server.listen(port,'0.0.0.0',()=>process.stderr.write(`Development probe listening on ${port}; not production and no journal writes\n`));return server;
}
if(process.argv[1]&&fileURLToPath(import.meta.url)===process.argv[1])start(Number(process.env.PORT||3000));
