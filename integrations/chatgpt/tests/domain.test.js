import test from 'node:test';
import assert from 'node:assert/strict';
import { dec } from '../domain/decimal.js';
import { plannedRisk,positionSize,tradeMetrics,performance } from '../domain/finance.js';
import { initialCase,applyEvent,assessCompleteness } from '../domain/lifecycle.js';
import { validateSchematic } from '../domain/visual.js';
import { hypotheticalComparison,evaluateTargets,atrAtDecision,bootstrapExpectancy,accountProgress } from '../domain/research.js';
import { validateTool } from '../core.js';
import { evaluateSetup } from '../domain/strategy.js';
import { riskStatistics } from '../domain/statistics.js';
import { normalizeInstrument,MarketDataProvider } from '../domain/market_data.js';
const id='00000000-0000-4000-8000-000000000020';
const fill=(kind,price,quantity,minute,fee='0')=>({kind,price,quantity,fee,time:`2026-12-02T10:${minute}:00Z`});
const context={contract_multiplier:'1',quote_currency:'USD'};
const position={direction:'long',mode:'actual_executed',execution_confirmed:true,close_confirmed:true,status:'closed',currency:'USD',initial_stop:'90',initial_target:'120',financing_cost:'0',fills:[fill('entry','100','10','00','1'),fill('exit','110','4','10','1'),fill('exit','120','6','20','1')]};
test('decimal arithmetic does not produce floating point money',()=>{
 assert.equal(dec('0.1').add('0.2').toString(),'0.3');
 assert.equal(dec('1000000000000.01').sub('1000000000000').toString(),'0.01');
 assert.throws(()=>dec(NaN));assert.throws(()=>dec('0.1234567890123'));assert.throws(()=>dec('1').div('0'));
});
test('long and short planned risk and RRR use signed stop placement',()=>{
 assert.equal(plannedRisk({direction:'long',entry:'100',stop:'95',target:'110'}).planned_rrr,'2');
 assert.equal(plannedRisk({direction:'short',entry:'100',stop:'105',target:'85'}).planned_rrr,'3');
 assert.throws(()=>plannedRisk({direction:'long',entry:'100',stop:'100'}));
 assert.throws(()=>plannedRisk({direction:'short',entry:'100',stop:'95'}));
 assert.throws(()=>plannedRisk({direction:'long',entry:'100',stop:'95',target:'90'}));
});
test('position size uses broker multiplier, conversion and floor-to-step',()=>{
 const r=positionSize({direction:'long',entry:'100',stop:'95',monetary_risk:'103',multiplier:'2',fx_rate:'1',quantity_step:'1'});
 assert.equal(r.quantity,'10');assert.equal(r.actual_monetary_risk,'100');assert.equal(r.unused_risk,'3');
 assert.throws(()=>positionSize({direction:'long',entry:'100',stop:'95',monetary_risk:'100',multiplier:'0',fx_rate:'1'}));
});
test('multiple fills and partial exits have independently calculated P&L and R',()=>{
 const r=tradeMetrics(position,context);assert.equal(r.gross_realised_pnl,'160');assert.equal(r.net_realised_pnl,'157');
 assert.equal(r.initial_monetary_risk,'100');assert.equal(r.realised_r,'1.57');assert.equal(r.price_based_r_estimate,'1.6');assert.equal(r.holding_seconds,1200);assert.equal(r.verified_performance_eligible,true);
 const short={...position,direction:'short',initial_stop:'110',initial_target:'80',fills:[fill('entry','100','10','00'),fill('exit','90','10','20')]};
 assert.equal(tradeMetrics(short,context).net_realised_pnl,'100');
});
test('weighted average fills are valued before each partial exit',()=>{
 const p={...position,fills:[fill('entry','100','5','00'),fill('entry','110','5','01'),fill('exit','120','4','10'),fill('exit','125','6','20')]};
 assert.equal(tradeMetrics(p,context).gross_realised_pnl,'180');
});
test('unknown costs, conversions and initial risk are never zero-filled',()=>{
 const p=structuredClone(position);delete p.fills[0].fee;
 const r=tradeMetrics(p,context);assert.equal(r.net_realised_pnl,null);assert.equal(r.verified_performance_eligible,false);
 assert.equal(tradeMetrics(position,{}).net_realised_pnl,null);
 assert.equal(tradeMetrics({...position,initial_stop:null},context).realised_r,null);
 assert.equal(tradeMetrics({...position,currency:'GBP'},context).gross_realised_pnl,null);
});
test('reported R is separate from monetary R and conflicting results are excluded',()=>{
 const r=tradeMetrics({...position,user_reported_r:'2',reported_net_pnl:'300',net_pnl_confirmed:true,costs_included:true},context);
 assert.equal(r.user_reported_r,'2');assert.equal(r.net_realised_pnl,null);assert.equal(r.realised_r,null);assert.equal(r.verified_performance_eligible,false);assert.ok(r.conflicts.length);
});
test('observations, hypothetical positions and account aggregates cannot enter actual performance',()=>{
 assert.equal(tradeMetrics({...position,mode:'paper_trading'},context).verified_performance_eligible,false);
 assert.equal(tradeMetrics({...position,execution_confirmed:false},context).verified_performance_eligible,false);
 assert.equal(performance([]).length,0);
});
test('performance separates currencies, counts zero outcomes and includes first loss in drawdown',()=>{
 const records=[['USD','-100','2026-12-02T10:00:00Z'],['USD','50','2026-12-02T10:10:00Z'],['USD','0','2026-12-02T10:20:00Z'],['GBP','100','2026-12-02T10:30:00Z']].map(([currency,pnl,time],i)=>({id:String(i),mode:'actual_executed',currency,exit_time:time,metrics:{verified_performance_eligible:true,net_realised_pnl:pnl,realised_r:null}}));
 const groups=performance(records);assert.equal(groups.length,2);
 const usd=groups.find(g=>g.currency==='USD');assert.equal(usd.net_pnl,'-50');assert.equal(usd.breakeven,1);assert.equal(usd.profit_factor,'0.5');assert.equal(usd.max_realised_balance_drawdown,'-100');assert.equal(usd.r_coverage,0);
 assert.equal(groups.find(g=>g.currency==='GBP').profit_factor,null);
});
test('missing actual exit times suppress ordered drawdown rather than invent chronology',()=>{
 const r=performance([{id:'x',mode:'actual_executed',currency:'USD',metrics:{verified_performance_eligible:true,net_realised_pnl:'-100',realised_r:null}}]);
 assert.equal(r[0].max_realised_balance_drawdown,null);
});
test('execution confirmation does not copy planned prices into actual fills',()=>{
 const planned=applyEvent(initialCase(),{action:'plan',data:{entry:'100',stop:'90',target:'120'}});
 const executed=applyEvent(planned,{action:'confirm_execution',position_id:id,data:{user_confirmed:true,mode:'actual_executed'}});
 assert.equal(executed.positions[0].fills.length,0);assert.equal(executed.positions[0].initial_stop,undefined);
 const a=assessCompleteness({id,entry_kind:'chart',case_state:executed});assert.match(a.suggested_follow_up_question,/long or short/);assert.equal(a.can_enter_verified_performance,false);
});
test('lifecycle preserves initial stop, partial exits and original plan',()=>{
 let state=applyEvent(initialCase(),{action:'plan',data:{entry:'99',stop:'89',target:'119'}});
 const event=(action,data)=>{state=applyEvent(state,{action,position_id:id,data});};
 event('confirm_execution',{user_confirmed:true,mode:'actual_executed',direction:'long',initial_stop:'90',fills:[fill('entry','100','10','00')]});
 event('modify_stop',{user_confirmed:true,reference:'price_breakeven'});
 assert.equal(state.positions[0].current_stop,'100');assert.equal(state.positions[0].initial_stop,'90');assert.equal(state.plan.entry,'99');
 event('partial_close',{user_confirmed:true,fill:fill('exit','110','4','10')});assert.equal(state.lifecycle,'partially_closed');
 event('close',{user_confirmed:true,fill:fill('exit','120','6','20'),financing_cost:'0'});assert.equal(state.lifecycle,'closed');
 assert.throws(()=>event('modify_stop',{user_confirmed:true,price:'95'}));
 assert.throws(()=>event('confirm_execution',{user_confirmed:true,mode:'actual_executed'}));
});
test('multiple positions remain distinct and ambiguity requires an explicit position ID',()=>{
 let state=applyEvent(initialCase(),{action:'confirm_execution',position_id:id,data:{user_confirmed:true,mode:'actual_executed'}});
 state=applyEvent(state,{action:'confirm_execution',position_id:id.replace(/020$/,'021'),data:{user_confirmed:true,mode:'actual_executed'}});
 assert.equal(state.positions.length,2);
 assert.throws(()=>applyEvent(state,{action:'modify_stop',data:{user_confirmed:true,price:'10'}}));
});
test('no unconfirmed modifications, negative costs or over-closes',()=>{
 assert.throws(()=>applyEvent(initialCase(),{action:'confirm_execution',position_id:id,data:{mode:'actual_executed'}}));
 assert.throws(()=>tradeMetrics({...position,fills:[fill('entry','100','1','00'),fill('exit','100','2','10')]},context));
 assert.throws(()=>tradeMetrics({...position,financing_cost:'-1'},context));
});
test('one targeted question uses retrieved account currency and does not ask strategy rules again',()=>{
 const state=applyEvent(initialCase(),{action:'confirm_execution',position_id:id,data:{user_confirmed:true,mode:'actual_executed',direction:'long',fills:[fill('entry','100','1','00')]}});
 const result=assessCompleteness({id,strategy_id:'known',case_state:state},{account:{currency:'GBP'},strategy:{rules:{target_r:'2'}}});
 assert.match(result.suggested_follow_up_question,/initial stop/);assert.ok(!result.missing_required_fields.some(k=>k.endsWith('.currency')));assert.equal(result.retrieved_context.strategy_rules.target_r,'2');
});
test('original observations survive retrospective review',()=>{
 let state=applyEvent(initialCase(),{action:'observation',data:{bias:'bullish',conditional_scenarios:[{trigger:'breakout'}]},user_statement:'Original thesis'});
 const before=JSON.stringify(state.observations);
 state=applyEvent(state,{action:'review',data:{summary:'Bias failed',conditional_outcomes:[{result:'untriggered'}]}});
 assert.equal(JSON.stringify(state.observations),before);
});
test('schematics reject fabricated OHLC and preserve explicit timeframe origins',()=>{
 const spec={basis:'schematic',price_path:[[0,0],[1,1]],trendlines:[{timeframe:'1H',label:'structure',points:[[0,0],[1,.5]]}]};
 const r=validateSchematic(spec);assert.equal(r.trendlines[0].timeframe,'1H');assert.match(r.label,/not verified/);
 assert.throws(()=>validateSchematic({...spec,candles:[{}]}));assert.throws(()=>validateSchematic({...spec,basis:'verified_ohlc'}));assert.throws(()=>validateSchematic({...spec,price_path:[[0,0],[1,2]]}));
});
test('hypothetical target comparisons distinguish expectancy and opportunity frequency',()=>{
 const r=hypotheticalComparison([{reward_r:'2',win_rate:'0.7',trades_per_period:'10'},{reward_r:'5',win_rate:'0.5',trades_per_period:'2'}]);
 assert.equal(r.scenarios[0].expectancy_r_per_trade,'1.1');assert.equal(r.scenarios[1].expectancy_r_per_trade,'2');assert.equal(r.scenarios[0].assumed_r_per_period,'11');assert.equal(r.scenarios[1].assumed_r_per_period,'4');
 assert.match(r.basis,/hypothetical/);
});
test('intrabar ambiguity is unresolved or explicitly stop-first, never optimistic',()=>{
 const data={direction:'long',entry:'100',stop:'90',targets:['2'],bars:[{time:'2026-12-02T10:00:00Z',open:'100',high:'125',low:'85',close:'110'}],source:{provider:'synthetic test',instrument:'TEST',timeframe:'1m',licensed_use_confirmed:true}};
 assert.equal(evaluateTargets(data).targets[0].simulated_r,null);assert.equal(evaluateTargets({...data,ambiguity_policy:'stop_first'}).targets[0].simulated_r,'-1');
});
test('ATR excludes candles closing after the decision time',()=>{
 const bars=[['00','100','102','98','100'],['01','100','104','98','102'],['02','102','106','100','104'],['03','104','1000','1','105']].map(([minute,open,high,low,close])=>({time:`2026-12-02T10:${minute}:00Z`,open,high,low,close}));
 const r=atrAtDecision({bars,period:2,decision_time:'2026-12-02T10:02:00Z'});assert.equal(r.current_atr,'6');assert.equal(r.last_included_candle,bars[2].time);
});
test('small samples suppress bootstrap confidence claims and prop snapshots never fabricate a pass',()=>{
 assert.equal(bootstrapExpectancy(['1','2']).available,false);
 const p=accountProgress({currency:'GBP',initial_capital:'10000',rule_definition:{}},{balance:'10100',equity:'10050',source:'account screenshot'});
 assert.equal(p.realised_profit,null);assert.equal(p.challenge_passed,null);assert.equal(p.daily_loss_headroom,null);
});
test('event tool schemas reject unknown actual facts and require explicit action shapes',()=>{
 assert.throws(()=>validateTool('record_case_event',{entry_id:id,expected_revision:1,client_request_id:'x',event:{action:'confirm_execution',data:{user_confirmed:false,mode:'actual_executed'}}}));
 assert.throws(()=>validateTool('record_case_event',{entry_id:id,expected_revision:1,client_request_id:'x',event:{action:'fill',data:{user_confirmed:true,fill:{price:'100',quantity:'1'}}}}));
});
test('partial actual facts are saved and questioning advances one field at a time',()=>{
 let s=applyEvent(initialCase(),{action:'confirm_execution',position_id:id,data:{user_confirmed:true,mode:'actual_executed',direction:'long',actual_entry_price:'100'}});
 let a=assessCompleteness({id,case_state:s});assert.match(a.suggested_follow_up_question,/quantity/);
 s=applyEvent(s,{action:'clarify',position_id:id,data:{user_confirmed:true,facts:{initial_quantity:'2'}}});
 a=assessCompleteness({id,case_state:s});assert.match(a.suggested_follow_up_question,/When was/);
 s=applyEvent(s,{action:'clarify',position_id:id,data:{user_confirmed:true,facts:{actual_entry_time:'2026-12-02T10:00:00Z'}}});
 assert.equal(s.positions[0].fills[0].price,'100');assert.equal(s.positions[0].fills[0].fee,undefined);
});
test('a reported full close can be saved while actual exit fills and P&L remain unknown',()=>{
 let s=applyEvent(initialCase(),{action:'confirm_execution',position_id:id,data:{user_confirmed:true,mode:'actual_executed',direction:'long',initial_stop:'90',currency:'USD',fills:[fill('entry','100','2','00')]}});
 s=applyEvent(s,{action:'close',position_id:id,data:{user_confirmed:true,user_reported_r:'2'}});
 const p=s.positions[0],m=tradeMetrics(p,context);assert.equal(p.status,'closed');assert.equal(p.close_fill_pending,true);assert.equal(m.net_realised_pnl,null);assert.equal(m.user_reported_r,'2');assert.equal(m.price_based_r_estimate,null);assert.equal(m.verified_performance_eligible,false);
});
test('corrections preserve original fills and record a separately supplied replacement history',()=>{
 let s=applyEvent(initialCase(),{action:'confirm_execution',position_id:id,data:{user_confirmed:true,mode:'actual_executed',direction:'long',fills:[fill('entry','100','2','00')]}});
 s=applyEvent(s,{action:'correction',position_id:id,data:{user_confirmed:true,target_event_id:id,reason:'Broker fill correction',replacement_fills:[fill('entry','101','2','00')]}});
 assert.equal(s.positions[0].fills[0].price,'101');assert.equal(s.positions[0].original_execution.fills[0].price,'100');assert.equal(s.positions[0].corrections[0].previous.fills[0].price,'100');
});
test('discretionary prose and inferred observations never become verified rule compliance',()=>{
 assert.equal(evaluateSetup({rules:{description:'Use a good setup'}},{}).status,'not_assessable');
 const strategy={id,rules:{conditions:[{field:'target_r',operator:'gte',value:'2',definition_status:'agreed'}]},version_status:'locked'};
 assert.equal(evaluateSetup(strategy,{target_r:{value:'3',source:'user_confirmed'}}).status,'satisfied');
 assert.equal(evaluateSetup(strategy,{target_r:{value:'3',source:'ai_inferred'}}).status,'unknown');
});
test('aliases can be ambiguous and a missing provider returns no fabricated market data',async()=>{
 assert.equal(normalizeInstrument('test',[{symbol:'TEST',aliases:[]},{symbol:'OTHER',aliases:['TEST']}]).status,'ambiguous');
 assert.equal((await new MarketDataProvider().candles({})).available,false);
});
test('statistical risk estimates require sufficient samples and disclose zero denominators',()=>{
 assert.equal(riskStatistics({returns:['0.01'],frequency_label:'daily'}).available,false);
 const args={returns:Array(30).fill('0.01'),frequency_label:'daily',risk_free_per_period:'0',values_r:Array.from({length:30},(_,i)=>i%2?'1':'-1'),seed:7};
 const first=riskStatistics(args),second=riskStatistics(args);assert.equal(first.sharpe,null);assert.equal(first.sortino,null);assert.deepEqual(first.monte_carlo,second.monte_carlo);assert.equal(first.monte_carlo.estimated_ruin_probability,null);
});
