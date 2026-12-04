import {randomUUID} from 'node:crypto';
import {signToken,verifyDraft} from './signing.mjs';
import {dec,sum,positive} from '../../supabase/functions/journal-gateway/domain/decimal.js';
const string={type:'string',maxLength:1000},price={type:'string',pattern:'^\\d+(\\.\\d{1,12})?$'},id={type:'string',format:'uuid'};
export const updateTools=[
 {name:'tj_list_open',description:'Read active trades and ideas, with last update and 24-hour reminder. No market-price conclusions.',inputSchema:{type:'object',properties:{},additionalProperties:false},annotations:{readOnlyHint:true}},
 {name:'tj_draft_update',description:'Draft an UNSAVED update to an existing case. Preserve original thesis and initial stop. Confirm actual execution for ideas, explicit closes and original-position fractions for partial exits. Unknown prices stay unknown.',inputSchema:{type:'object',properties:{case_id:id,request_id:id,action:{type:'string',enum:['note','activate','move_stop','partial_close','full_close','cancel','missed']},user_note_raw:{type:'string',maxLength:30000},user_note_simple:{type:'array',items:string,maxItems:3},ai_note_simple:{type:'array',items:string,maxItems:3},exit:price,current_stop:price,entry:price,close_fraction:price,outcome:{type:'string',enum:['Win','Loss','Breakeven','Unknown']},reported_r:{type:'string',pattern:'^-?\\d+(\\.\\d{1,12})?$'},what_went_right:string,what_went_wrong:string,lesson:string,trade_taken:{type:'boolean'},occurred_at:{type:'string',format:'date-time'},pnl:{type:'string',description:'Gross realised P&L before separately supplied costs; never inferred.',pattern:'^-?\\d+(\\.\\d{1,12})?$'},costs:price,currency:{type:'string',maxLength:10}},required:['case_id','action','user_note_raw'],additionalProperties:false},annotations:{readOnlyHint:true}},
 {name:'tj_send_update',description:'Append the exact reviewed update to its existing trade only after explicit send to TJ. Reuse its signed request ID. Conflicting revisions require a new draft.',inputSchema:{type:'object',properties:{draft_token:{type:'string',maxLength:100000},client_request_id:id,confirmed:{type:'boolean',const:true}},required:['draft_token','client_request_id','confirmed'],additionalProperties:false},annotations:{readOnlyHint:false,idempotentHint:true,destructiveHint:false}}
];
export function draftUpdate(input,trade,context,options){
 if(!trade||trade.case_id!==input.case_id)throw Error('Select an existing trade from tj_list_open.');
 const action=input.action,status=trade.status;
 if(['activate','cancel','missed'].includes(action)&&status!=='Idea')throw Error('This action requires an idea.');
 if(action==='activate'&&input.trade_taken!==true)throw Error('Confirm that you actually took this trade.');
 if(['move_stop','partial_close','full_close'].includes(action)&&status!=='Active')throw Error('Only active trades can be managed or closed.');
 if(action==='move_stop'&&!input.current_stop)throw Error('Supply the new stop price.');
 const exited=sum((trade.exits||[]).map(x=>x.fraction));let fraction=null;
 if(action==='partial_close'){fraction=positive(input.close_fraction,'fraction of original position');if(!input.exit||fraction.add(exited).cmp('1')>=0)throw Error('Partial close needs its actual exit and a fraction leaving an open remainder.');}
 if(action==='full_close')fraction=dec('1').sub(exited);
 if(input.occurred_at&&!Number.isFinite(Date.parse(input.occurred_at)))throw Error('Invalid event time');
 const allowed=['user_note_raw','user_note_simple','ai_note_simple','exit','current_stop','entry','outcome','reported_r','what_went_right','what_went_wrong','lesson','occurred_at','pnl','costs','currency','trade_taken'];
 const changes=Object.fromEntries(allowed.filter(k=>input[k]!==undefined).map(k=>[k,input[k]]));
 if(fraction)changes.close_fraction=fraction.toString();
 const update={request_id:input.request_id||randomUUID(),kind:'update',case_id:trade.case_id,expected_revision:trade.revision,action,changes};
 return signUpdate(update,context,options);
}
// The same owner-bound signature implementation serves capture, update, text and widget.
function signUpdate(card,context,{secret,now=Date.now()}){
 // Sign through the shared primitive; no persistence or database call here.
 return {card,draft_token:signToken(card,context.owner_id,secret,now),markdown:updateMarkdown(card),saved:false,environment:'development'};
}

export function verifyUpdate(token,owner,secret,now){const card=verifyDraft(token,owner,secret,now);if(card.kind!=='update')throw Error('This is not an update draft');return card;}
export function updateMarkdown(card){return ['**T-Journal update — NOT SAVED**',`Case: ${card.case_id} · ${card.action} · revision ${card.expected_revision}`, ...Object.entries(card.changes).map(([k,v])=>`${k.replaceAll('_',' ')}: ${Array.isArray(v)?v.join('; '):v}`),`Request ID: ${card.request_id}`,'Review this update, then say **send to TJ**. The original thesis and initial stop are preserved.'].join('\n\n');}
