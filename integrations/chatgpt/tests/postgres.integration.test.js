// Runs only against the disposable loopback PostgREST test service.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createHmac,randomUUID } from 'node:crypto';
import { createJournal } from '../core.js';

const rest=process.env.TJOURNAL_TEST_REST_URL;
test('real PostgreSQL acceptance: strategy → original → plan → execution → partial close → review', {skip:!rest}, async()=>{
 assert.equal(new URL(rest).hostname,'127.0.0.1');assert.equal(new URL(rest).port,'55433');
 const encode=v=>Buffer.from(JSON.stringify(v)).toString('base64url');
 const payload=encode({role:'service_role',exp:Math.floor(Date.now()/1000)+3600});
 const head=encode({alg:'HS256',typ:'JWT'});
 const signature=createHmac('sha256','tjournal-synthetic-staging-key-not-a-production-credential').update(head+'.'+payload).digest('base64url');
 const token=head+'.'+payload+'.'+signature;
 const owner='00000000-0000-4000-8000-000000001001';
 const other='00000000-0000-4000-8000-000000001002';
 const storage=new Map();let failUpload=false;
 const fetcher=async(url,options={})=>{
   const path=new URL(url).pathname;
   if(path.startsWith('/storage/')){
     const storageKey=path.replace('/storage/v1/object/authenticated/','').replace('/storage/v1/object/','');
     if(options.method==='POST'){
       if(failUpload)return new Response(JSON.stringify({error:'Synthetic outage'}),{status:503});
       if(storage.has(storageKey))return new Response(JSON.stringify({error:'Duplicate',statusCode:'409'}),{status:409});
       storage.set(storageKey,Buffer.from(options.body));return new Response('{}',{status:200});
     }
     return storage.has(storageKey)?new Response(storage.get(storageKey)):new Response('{}',{status:404});
   }
   const target=url.replace('/rest/v1/','/');
   const response=await fetch(target,options);
   if(!response.ok){const data=await response.clone().json();if(!['40001','23505'].includes(data.code))console.error('Staging REST error',response.status,data);}
   return response;
 };
 const journal=createJournal({url:rest,key:token,fetcher});
 const call=(name,args={})=>journal.call(owner,name,args,'https://trading-journal-tools.saanyan002.chatgpt.site');
 const run=randomUUID();
 const draft=await call('manage_strategy_version',{action:'create_draft',client_request_id:run+'-strategy',definition:{name:'Staging strategy '+run,version:'v1',original_explanation:'Use a structural stop and target 2R.',rules:{target_r:'2'}}});
 const locked=await call('manage_strategy_version',{action:'lock',client_request_id:run+'-lock',strategy_id:draft.record_id,expected_revision:draft.revision});
 assert.equal(locked.strategy.version_status,'locked');
 const account=await call('register_trading_context',{kind:'account',client_request_id:run+'-account',account:{name:'Staging account '+run,currency:'USD',initial_capital:'10000'}});
 const instrument=await call('register_trading_context',{kind:'instrument',client_request_id:run+'-instrument',instrument:{symbol:'test',broker:'synthetic-'+run,quote_currency:'USD',contract_multiplier:'1',specification_source:'Synthetic staging fixture',effective_at:'2020-01-01T00:00:00Z'}});
 const accountRetry=await call('register_trading_context',{kind:'account',client_request_id:run+'-account',account:{name:'Staging account '+run,currency:'USD',initial_capital:'10000'}});
 assert.equal(accountRetry.duplicate,true);
 let record=await call('create_journal_entry',{title:'Synthetic acceptance case '+run,client_request_id:run+'-case',symbol:'TEST',strategy_id:locked.record_id,account_id:account.record_id,instrument_id:instrument.record_id});
 const caseId=record.id,positionId=randomUUID();let revision=record.revision;
 const event=async(action,data,extra={})=>{
   const args={entry_id:caseId,expected_revision:revision,client_request_id:run+'-'+randomUUID(),event:{action,data,...extra}};
   const r=await call('record_case_event',args);revision=r.revision;return {r,args};
 };
 const original=await event('observation',{bias:'bullish',analysis:'Original pre-trade thesis'},{user_statement:'Exact pre-trade reasoning',observed_at:'2026-12-02T09:00:00Z'});
 const image=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWZ0AAAAASUVORK5CYII=','base64');
 failUpload=true;
 await assert.rejects(call('attach_chart_image',{entry_id:caseId,filename:'synthetic.png',image_base64:image.toString('base64')}),{code:'UPLOAD_FAILED'});
 assert.equal((await call('get_case_intelligence',{entry_id:caseId})).entry.id,caseId);
 failUpload=false;
 const asset=await call('attach_chart_image',{entry_id:caseId,filename:'synthetic.png',image_base64:image.toString('base64')});
 assert.equal(asset.storage_receipt.stored,true);assert.equal(asset.byte_size,image.length);
 const retry=await call('attach_chart_image',{entry_id:caseId,filename:'synthetic.png',image_base64:image.toString('base64')});assert.equal(retry.duplicate,true);assert.equal(storage.size,1);
 assert.deepEqual([...storage.values()][0],image);
 const storageKey=[...storage.keys()][0];storage.set(storageKey,Buffer.from('corrupt fixture'));
 await assert.rejects(call('attach_chart_image',{entry_id:caseId,filename:'synthetic.png',image_base64:image.toString('base64')}),{code:'INTEGRITY_CONFLICT'});
 storage.set(storageKey,image);
 const attempts=(await call('get_case_intelligence',{entry_id:caseId})).attachment_attempts;
 assert.ok(attempts.some(a=>a.status==='failed'));assert.ok(attempts.some(a=>a.status==='stored'));
 await call('save_chart_schematic',{entry_id:caseId,client_request_id:run+'-schematic',schematic:{basis:'schematic',original_asset_id:asset.id,price_path:[[0,.2],[.5,.4],[1,.8]],trendlines:[{timeframe:'1H',points:[[0,.1],[1,.5]]}]}});
 await event('plan',{direction:'long',entry:'99',stop:'89',target:'119',setup_class:'breakout_retest',execution_timeframe:'3M'});
 await event('confirm_execution',{user_confirmed:true,mode:'actual_executed',direction:'long'},{position_id:positionId});
 let intelligence=await call('get_case_intelligence',{entry_id:caseId});
 assert.equal(intelligence.entry.case_state.positions[0].fills.length,0);
 assert.match(intelligence.assessment.suggested_follow_up_question,/entry price/);
 await event('fill',{user_confirmed:true,fill:{price:'100',quantity:'10',fee:'1',time:'2026-12-02T10:00:00Z'}},{position_id:positionId});
 await event('clarify',{user_confirmed:true,facts:{initial_stop:'90',initial_target:'120'}},{position_id:positionId});
 await event('modify_stop',{user_confirmed:true,reference:'price_breakeven'},{position_id:positionId,observed_at:'2026-12-02T10:05:00Z'});
 await event('partial_close',{user_confirmed:true,fill:{price:'110',quantity:'4',fee:'1',time:'2026-12-02T10:10:00Z'}},{position_id:positionId});
 await event('close',{user_confirmed:true,fill:{price:'120',quantity:'6',fee:'1',time:'2026-12-02T10:20:00Z'},financing_cost:'0',user_reported_r:'2'},{position_id:positionId});
 await event('review',{summary:'Outcome review',original_event_id:original.r.event_id,conditional_outcomes:[{scenario:'bullish continuation',result:'triggered'}]});
 const repeated=await call('record_case_event',original.args);assert.equal(repeated.duplicate,true);assert.equal(repeated.revision,revision);
 intelligence=await call('get_case_intelligence',{entry_id:caseId});
 const p=intelligence.entry.case_state.positions[0];assert.equal(p.initial_stop,'90');assert.equal(p.current_stop,'100');assert.equal(p.metrics.net_realised_pnl,'157');assert.equal(p.metrics.realised_r,'1.57');assert.equal(p.metrics.user_reported_r,'2');
 assert.ok(intelligence.events.some(e=>e.payload.user_statement==='Exact pre-trade reasoning'));
 await call('record_account_snapshot',{account_id:account.record_id,client_request_id:run+'-snapshot',balance:'10157',equity:'10157',realised_pnl:'157',source:'Synthetic acceptance snapshot'});
 const stats=await call('get_performance_intelligence',{account_id:account.record_id});assert.equal(stats.groups[0].net_pnl,'157');assert.equal(stats.groups[0].trades,1);
 const changed=await call('update_journal_entry',{entry_id:caseId,expected_revision:revision,changes:{symbol:'OTHER',strategy_id:null,account_id:null,instrument_id:null}});revision=changed.revision;
 const frozen=await call('get_performance_intelligence',{account_id:account.record_id,strategy_id:locked.record_id,symbol:'TEST',group_by:['strategy_id','symbol']});
 assert.equal(frozen.groups[0].net_pnl,'157');assert.equal(frozen.groups[0].symbol,'TEST');
 const matches=await call('search_journal_cases',{query:'Exact pre-trade reasoning'});assert.ok(matches.items.some(e=>e.id===caseId));
 await assert.rejects(journal.call(other,'get_case_intelligence',{entry_id:caseId},'https://trading-journal-tools.saanyan002.chatgpt.site'),{code:'NOT_FOUND'});
 const requests=[0,1].map(i=>({entry_id:caseId,expected_revision:revision,client_request_id:run+'-race-'+i,event:{action:'note',data:{text:'Concurrent note '+i}}}));
 const race=await Promise.allSettled(requests.map(args=>call('record_case_event',args)));assert.equal(race.filter(r=>r.status==='fulfilled').length,1);assert.equal(race.filter(r=>r.status==='rejected'&&r.reason.code==='CONFLICT').length,1);
 console.log('PASS end-to-end relational lifecycle; original byte retention checked against a controlled storage fixture, not production Supabase Storage');
});
