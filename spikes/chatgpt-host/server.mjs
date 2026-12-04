// Isolated development spike. No database, bridge secret or product imports.
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {createHash,randomUUID} from 'node:crypto';
import {fileURLToPath} from 'node:url';

export const RESOURCE='ui://tj-spike/widget.html';
export const MIME='text/html+skybridge';
const widget=await readFile(new URL('./widget.html',import.meta.url),'utf8');
const fileSchema={type:'object',properties:{download_url:{type:'string'},file_id:{type:'string'},mime_type:{type:'string'},file_name:{type:'string'}},required:['download_url','file_id'],additionalProperties:false};
export const tool={name:'tj_spike',title:'T-Journal development host probe',description:'Read-only compatibility probe. Return a widget or verify its callback nonce; optionally hash an explicitly authorised test file. Never saves journal data.',inputSchema:{type:'object',properties:{action:{type:'string',enum:['show','callback','image_probe']},nonce:{type:'string',maxLength:100},image:fileSchema,expected_sha256:{type:'string',pattern:'^[a-f0-9]{64}$'}},additionalProperties:false},annotations:{readOnlyHint:true,destructiveHint:false,openWorldHint:true,idempotentHint:true},_meta:{ui:{resourceUri:RESOURCE,visibility:['model','app']},'openai/outputTemplate':RESOURCE,'openai/widgetAccessible':true,'openai/fileParams':['image']}};
const ok=result=>({content:[{type:'text',text:JSON.stringify(result)}],structuredContent:result});
async function imageProbe(args,fetcher){
 if(!args.image)return {image_received:false,original_bytes_verified:false,reason:'No host-authorised file was supplied. Do not fabricate image data.',fallback:'After a confirmed send, use the existing private upload page for that case.'};
 const source=new URL(args.image.download_url);
 if(source.protocol!=='https:'||source.port||source.username||source.password||!['oaiusercontent.com','openai.com'].some(domain=>source.hostname===domain||source.hostname.endsWith('.'+domain)))throw Error('Only an authorised OpenAI file URL is accepted by this bounded development probe');
 const response=await fetcher(source,{redirect:'error',signal:AbortSignal.timeout(15000)});
 if(!response.ok)throw Error('Authorised file could not be downloaded');
 if(!response.body)throw Error('No file body returned');
 const reader=response.body.getReader();const hash=createHash('sha256');let size=0;
 while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>5242880){await reader.cancel();throw Error('Development probe is limited to 5 MiB');}hash.update(value);}
 const digest=hash.digest('hex');
 return {image_received:true,byte_count:size,sha256:digest,original_bytes_verified:args.expected_sha256?digest===args.expected_sha256:null,verification_basis:args.expected_sha256?'compared_with_explicit_original_checksum':'downloaded_bytes_only; original checksum not supplied',file_name:args.image.file_name||null,journal_saved:false};
}
export async function rpc(message,{fetcher=fetch}={}){
 const id=message?.id??null;
 if(message?.jsonrpc!=='2.0'||typeof message.method!=='string')return {jsonrpc:'2.0',id,error:{code:-32600,message:'Invalid Request'}};
 const capabilities={tools:{},resources:{}};let result;
 if(message.method==='notifications/initialized')return null;
 if(message.method==='initialize')result={protocolVersion:'2025-11-25',capabilities,serverInfo:{name:'tjournal-development-spike',version:'0.1.0'},instructions:'Development compatibility probe only. Do not save trading data. Report host and original-file evidence separately.'};
 else if(message.method==='server/discover')result={supportedVersions:['2026-07-28'],capabilities};
 else if(message.method==='ping')result={};
 else if(message.method==='tools/list')result={tools:[tool]};
 else if(message.method==='resources/list')result={resources:[{uri:RESOURCE,name:'T-Journal diagnostic widget',mimeType:MIME}]};
 else if(message.method==='resources/read'){
  if(message.params?.uri!==RESOURCE)return {jsonrpc:'2.0',id,error:{code:-32602,message:'Unknown resource'}};
  result={contents:[{uri:RESOURCE,mimeType:MIME,text:widget,_meta:{'openai/widgetDescription':'Read-only ChatGPT callback diagnostic, no journal capture.','openai/widgetCSP':{connect_domains:[],resource_domains:[]}}}]};
 }else if(message.method==='tools/call'){
  try{
   if(message.params?.name!=='tj_spike')throw Error('Unknown development tool');
   const args=message.params.arguments||{};
   if(Object.keys(args).some(k=>!['action','nonce','image','expected_sha256'].includes(k)))throw Error('Unknown argument');
   if(!['show','callback','image_probe'].includes(args.action||'show'))throw Error('Unknown action');
   if(args.action==='callback'){
    if(typeof args.nonce!=='string'||!args.nonce||args.nonce.length>100)throw Error('Callback nonce required');
    result=ok({callback_confirmed:true,nonce:args.nonce,journal_saved:false});
   }else if(args.action==='image_probe')result=ok(await imageProbe(args,fetcher));
   else result=ok({probe:'widget',receipt_id:randomUUID(),journal_saved:false,host_callback_verified:false});
  }catch(error){result={isError:true,content:[{type:'text',text:JSON.stringify({error:error.message,journal_saved:false})}]};}
 }else return {jsonrpc:'2.0',id,error:{code:-32601,message:'Method not found'}};
 return {jsonrpc:'2.0',id,result};
}
export function start(port=3000){
 const server=createServer(async(req,res)=>{
  const headers={'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'};
  if(req.url==='/'&&req.method==='GET'){res.writeHead(200,{...headers,'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'"});res.end(widget);return;}
  if(req.url!=='/mcp'||req.method!=='POST'){res.writeHead(404,headers);res.end();return;}
  try{let size=0;const chunks=[];for await(const chunk of req){size+=chunk.length;if(size>65536){res.writeHead(413,headers);res.end();return;}chunks.push(chunk);}const response=await rpc(JSON.parse(Buffer.concat(chunks).toString('utf8')));res.writeHead(response?200:202,{...headers,'Content-Type':'application/json'});res.end(response?JSON.stringify(response):undefined);}catch{res.writeHead(400,{...headers,'Content-Type':'application/json'});res.end(JSON.stringify({error:'Invalid JSON request'}));}
 });server.listen(port,'0.0.0.0',()=>process.stderr.write(`Development probe listening on ${port}; not production and no journal writes\n`));return server;
}
if(process.argv[1]&&fileURLToPath(import.meta.url)===process.argv[1])start(Number(process.env.PORT||3000));
