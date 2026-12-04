import {filterSchema} from './filters.mjs';
import {signToken} from './signing.mjs';
export {verifyDraft} from './signing.mjs';
import {createHmac,timingSafeEqual,randomUUID} from 'node:crypto';
import {updateTools,updateMarkdown} from './updates.mjs';
import {plannedRisk} from '../../supabase/functions/journal-gateway/domain/finance.js';
import {positive} from '../../supabase/functions/journal-gateway/domain/decimal.js';
const obj=(properties,required=[])=>({type:'object',properties,required,additionalProperties:false});
const str=maxLength=>({type:'string',maxLength});
const decimal={type:'string',pattern:'^\\d+(\\.\\d{1,12})?$'};
const uuid={type:'string',format:'uuid'};
const choices=(...values)=>({type:'string',enum:values});
const lines={type:'array',items:str(1000),maxItems:3};
const file=obj({download_url:str(12000),file_id:str(300),mime_type:str(100),file_name:str(200)},['download_url','file_id']);
export const inputSchema=obj({prior_draft_token:str(100000),request_id:uuid,title:str(300),status:choices('Idea','Active','Closed','Cancelled','Missed'),trade_taken:{type:'boolean'},instrument:str(100),asset_class:choices('FX','Indices','Commodities','Crypto','Stocks','Futures','Unknown'),direction:choices('Long','Short','Unknown'),strategy:obj({id:uuid,name:str(200),original_explanation:str(10000)}),setup_type:choices('Breakout','Pullback/Retest','Reversal','Range','Trend continuation','News/Event','Other','Unknown'),analysis_timeframe:str(30),entry_timeframe:str(30),opened_at:{type:'string',format:'date-time'},closed_at:{type:'string',format:'date-time'},entry:decimal,stop:decimal,targets:{type:'array',items:decimal,maxItems:5},exit:decimal,outcome:choices('Win','Loss','Breakeven','Unknown'),reported_r:{type:'string',pattern:'^-?\\d+(\\.\\d{1,12})?$'},pnl:{type:'string',description:'Gross realised P&L before separately supplied costs; never inferred.',pattern:'^-?\\d+(\\.\\d{1,12})?$'},costs:decimal,currency:str(10),user_note_raw:str(30000),user_note_simple:lines,ai_note_simple:lines,tags:{type:'array',items:choices('Early entry','Moved stop','FOMO','Revenge','Oversized','Followed plan'),maxItems:6},confidence:{type:'integer',minimum:1,maximum:5},images:{type:'array',items:file,maxItems:5}},['user_note_raw']);
export const tools=[
 ...updateTools,
 {name:'tj_get_stats',description:'Read server-computed development statistics with the same filters as Trades. Price R first, reported R fallback; coverage and sample warnings always included. Ideas and unknown R are excluded from performance. Money only with known P&L and costs.',inputSchema:filterSchema,annotations:{readOnlyHint:true,idempotentHint:true}},
 {name:'tj_start',description:'Start this development journal chat. Return connection, existing strategies/instruments and open-trade count. No trade is saved.',inputSchema:obj({}),annotations:{readOnlyHint:true,destructiveHint:false,idempotentHint:true}},
 {name:'tj_draft_entry',description:'Prepare an UNSAVED structured card and markdown rendering. Preserve user words verbatim, label AI notes, never guess levels. Reuse request_id when editing. No journal/image/strategy writes.',inputSchema,annotations:{readOnlyHint:true,destructiveHint:false,idempotentHint:true},_meta:{'openai/fileParams':['images']}},
 {name:'tj_send_entry',description:'Save the exact owner-bound draft ONLY after Send to TJ or explicit typed send to TJ. Keep the card request ID for retries. Images need authorised file descriptors; unavailable bytes are reported explicitly.',inputSchema:obj({draft_token:str(100000),client_request_id:uuid,confirmed:{type:'boolean',const:true},images:{type:'array',items:file,maxItems:5}},['draft_token','client_request_id','confirmed']),annotations:{readOnlyHint:false,destructiveHint:false,idempotentHint:true},_meta:{'openai/fileParams':['images']}},
];
const uid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const normalizeName=v=>String(v||'').normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu,' ').trim().replace(/\s+/g,' ');
const aliases={EU:'EURUSD',EURUSD:'EURUSD',FIBER:'EURUSD',FIBRE:'EURUSD',GU:'GBPUSD',GBPUSD:'GBPUSD',CABLE:'GBPUSD',GOLD:'XAUUSD',XAUUSD:'XAUUSD',BTCUSD:'BTCUSD',BITCOIN:'BTCUSD'};
export function normalizeSymbol(value){const key=String(value||'').trim().toUpperCase().replace(/[\s/_.-]/g,'');return key?aliases[key]||key:null;}
function validate(schema,value,path='arguments'){
 if(value===null||value===undefined)throw Error(`${path} is missing`);
 if(schema.const!==undefined&&value!==schema.const)throw Error(`${path} needs explicit confirmation`);
 if(schema.type==='object'){if(typeof value!=='object'||Array.isArray(value))throw Error(`${path} must be an object`);for(const key of schema.required||[])if(!(key in value))throw Error(`${path}.${key} required`);for(const [key,v] of Object.entries(value)){if(!schema.properties[key])throw Error(`Unknown ${path}.${key}`);validate(schema.properties[key],v,`${path}.${key}`);}}
 if(schema.type==='string'&&(typeof value!=='string'||value.length>(schema.maxLength||Infinity)||(schema.enum&&!schema.enum.includes(value))||(schema.pattern&&!new RegExp(schema.pattern).test(value))||(schema.format==='uuid'&&!uid.test(value))||(schema.format==='date-time'&&(!/(Z|[+-]\d\d:\d\d)$/.test(value)||!Number.isFinite(Date.parse(value))))))throw Error(`Invalid ${path}`);
 if(schema.type==='array'){if(!Array.isArray(value)||value.length>schema.maxItems)throw Error(`Invalid ${path}`);value.forEach((v,i)=>validate(schema.items,v,`${path}[${i}]`));}
 if(schema.type==='boolean'&&typeof value!=='boolean')throw Error(`Invalid ${path}`);
 if(schema.type==='integer'&&(!Number.isInteger(value)||value<schema.minimum||value>schema.maximum))throw Error(`Invalid ${path}`);
}
export function validateTool(name,args){const t=tools.find(t=>t.name===name);if(!t)throw Error('Unknown development tool');validate(t.inputSchema,args);}
function session(time){if(!time)return 'Unknown';const h=Number(new Intl.DateTimeFormat('en-GB',{timeZone:'Europe/London',hour:'2-digit',hourCycle:'h23'}).format(new Date(time)));return h>=13&&h<16?'Overlap':h>=8&&h<16?'London':h>=13&&h<22?'New York':h<8?'Asia':'Unknown';}
export function renderMarkdown(card){const text=v=>String(v??'Unknown').replace(/[|<>]/g,' ');return [
 '**T-Journal draft — NOT SAVED**',`**${text(card.instrument)} · ${text(card.status)} · ${text(card.direction)}**`,
 `Strategy: ${text(card.strategy?.name)}${card.strategy?.proposed?' (new draft proposed)':''} | Setup: ${text(card.setup_type)}`,
 `Analysis / entry timeframes: ${text(card.analysis_timeframe)} / ${text(card.entry_timeframe)} | Session: ${text(card.session)}`,
 `Entry: ${text(card.entry)} | Initial stop: ${text(card.stop)} | Targets: ${card.targets.length?card.targets.map(text).join(', '):'Unknown'}`,
 `Planned R:R: ${text(card.planned_rr)} | Drawing: ${card.drawing.basis==='levels'?'known levels':'Needs levels'}`,
 `Exit: ${text(card.exit)} | Outcome (reported): ${text(card.outcome)} | R (reported): ${text(card.reported_r)} | Gross P&L: ${text(card.pnl)} | Costs: ${text(card.costs)} | Currency: ${text(card.currency)}`,
 `Tags: ${card.tags.length?card.tags.map(text).join(', '):'none supplied'} | Confidence (user only): ${text(card.confidence)} | Monetary risk: Unknown unless supplied with size/specifications`,
 '**My notes (verbatim)**',card.user_note_raw||'(No user words supplied)',
 '**My notes (short)**',...card.user_note_simple.map(x=>'- '+text(x)),
 '**AI notes (AI interpretation)**',...card.ai_note_simple.map(x=>'- '+text(x)),
 `Images: ${card.image_refs.length?`${card.image_refs.length} referenced; none stored before confirmation`:'none supplied'}`,
 `Request ID: ${card.request_id}`,'Reply **send to TJ** to save this card, or state your corrections. No trade has been saved.',
 ].join('\n\n');}
export function draftEntry(input,context,{secret,now=Date.now()}={}){
 validate(inputSchema,input);if(!context?.owner_id||!uid.test(context.owner_id))throw Error('Linked account required');
 const status=input.status||'Idea';if(['Active','Closed'].includes(status)&&input.trade_taken!==true)throw Error('Active/Closed requires your explicit statement that the trade was taken');
 if(input.closed_at&&input.opened_at&&Date.parse(input.closed_at)<Date.parse(input.opened_at))throw Error('Close time precedes actual entry');
 for(const key of ['entry','stop','exit'])if(input[key])positive(input[key],key);for(const t of input.targets||[])positive(t,'target');
 const instrument=normalizeSymbol(input.instrument),strategies=context.strategies||[];let strategy=null;
 if(input.strategy?.id){strategy=strategies.find(s=>s.id===input.strategy.id);if(!strategy)throw Error('Selected strategy is not available to this account');}
 else if(input.strategy?.name){const matches=strategies.filter(s=>normalizeName(s.name)===normalizeName(input.strategy.name));if(matches.length>1)throw Error('More than one strategy version matches; select its ID');strategy=matches[0]||{id:null,name:input.strategy.name.trim(),original_explanation:input.strategy.original_explanation||input.strategy.name,proposed:true};}
 let planned_rr=null;if(input.entry&&input.stop&&input.direction&&input.direction!=='Unknown'){planned_rr=plannedRisk({direction:input.direction.toLowerCase(),entry:input.entry,stop:input.stop,target:input.targets?.[0]}).planned_rrr;}
 const card={version:1,request_id:input.request_id||randomUUID(),title:input.title?.trim()||`${instrument||'Unknown instrument'} · ${status}`,status,trade_taken:input.trade_taken===true,instrument,asset_class:input.asset_class||(instrument&&['EURUSD','GBPUSD','USDJPY','AUDUSD','USDCAD','USDCHF','NZDUSD'].includes(instrument)?'FX':'Unknown'),direction:input.direction||'Unknown',strategy:strategy?{id:strategy.id||null,name:strategy.name,version:strategy.version||'v1',original_explanation:strategy.original_explanation||null,proposed:!!strategy.proposed}:null,setup_type:input.setup_type||'Unknown',analysis_timeframe:input.analysis_timeframe||null,entry_timeframe:input.entry_timeframe||null,session:session(input.opened_at),entry:input.entry||null,stop:input.stop||null,targets:input.targets||[],exit:input.exit||null,opened_at:input.opened_at||null,closed_at:input.closed_at||null,outcome:input.outcome||'Unknown',reported_r:input.reported_r??null,pnl:input.pnl??null,costs:input.costs??null,currency:input.currency||null,user_note_raw:input.user_note_raw,user_note_simple:input.user_note_simple||[],ai_note_simple:input.ai_note_simple||[],tags:input.tags||[],confidence:input.confidence??null,planned_rr,image_refs:(input.images||[]).map(f=>({file_id:f.file_id,file_name:f.file_name||null,mime_type:f.mime_type||null,status:'not_stored'}))};
 card.drawing={basis:card.entry&&card.stop&&card.targets.length&&card.direction!=='Unknown'?'levels':'needs_levels',direction:card.direction,entry:card.entry,stop:card.stop,targets:card.targets};
 return signedCard(card,context.owner_id,secret,now);
}

export function signedCard(card,owner_id,secret,now=Date.now()){return {card,draft_token:signToken(card,owner_id,secret,now),markdown:card.kind==='update'?updateMarkdown(card):renderMarkdown(card),saved:false,environment:'development'};}
