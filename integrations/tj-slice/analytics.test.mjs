import {test} from 'node:test';import assert from 'node:assert/strict';import {enrichTrade} from './analytics.mjs';
const base={status:'Closed',direction:'Long',entry:'100',stop:'95',exit:'110'};
test('price R is primary without P&L and uses initial stop',()=>{const t=enrichTrade({...base,reported_r:'9',current_stop:'100'});assert.equal(t.realised_r,'2');assert.equal(t.r_basis,'R (price)');assert.equal(t.outcome,'Win');});
test('weighted partial fills require complete known original fractions',()=>{assert.equal(enrichTrade({...base,exits:[{fraction:'0.5',price:'110'},{fraction:'0.5',price:'105'}]}).price_r,'1.5');assert.equal(enrichTrade({...base,exits:[{fraction:'0.5',price:'110'}]}).realised_r,null);});
test('unknown is not breakeven; reported R is a separately labelled fallback',()=>{assert.equal(enrichTrade({...base,exit:null}).outcome,'Unknown');assert.equal(enrichTrade({...base,exit:null,reported_r:'-1'}).r_basis,'R (reported)');assert.equal(enrichTrade({...base,exit:'100'}).outcome,'Breakeven');assert.equal(enrichTrade({...base,status:'Idea'}).realised_r,null);});
test('short price R and invalid zero risk are handled without guessing',()=>{assert.equal(enrichTrade({...base,direction:'Short',stop:'105',exit:'90'}).price_r,'2');assert.equal(enrichTrade({...base,stop:'100'}).price_r,null);});
import {getStats} from './analytics.mjs';
const fixture=[
 {...base,id:'1',strategy_name:'A',closed_at:'2026-12-01T10:00:00Z',planned_rr:'2',tags:['Followed plan'],pnl:'100',costs:'5',currency:'USD'},
 {...base,id:'2',strategy_name:'A',exit:'95',closed_at:'2026-12-02T10:00:00Z',planned_rr:'2',tags:['Early entry'],pnl:'-50',costs:'2',currency:'USD'},
 {...base,id:'3',strategy_name:'B',exit:'100',closed_at:'2026-12-03T10:00:00Z',planned_rr:'2'},
 {...base,id:'4',strategy_name:'B',exit:'107.5',closed_at:'2026-12-04T10:00:00Z',planned_rr:'2',tags:['Followed plan']},
 {...base,id:'5',strategy_name:'B',exit:null,reported_r:'-0.5',closed_at:'2026-12-05T10:00:00Z',planned_rr:'2',pnl:'1000',currency:'USD'},
 {...base,id:'6',exit:null,closed_at:'2026-12-06T10:00:00Z'},
 {...base,id:'idea',status:'Idea'}, {...base,id:'active',status:'Active'}
];
test('hand fixture [2,-1,0,1.5,-.5]: total 2R, mean .4, win40%, PF7/3, DD1R',()=>{
 const s=getStats(fixture);assert.equal(s.total_trades,7);assert.equal(s.ideas,1);assert.equal(s.summary.count,5);assert.equal(s.summary.closed,6);assert.equal(s.summary.total_r,'2');assert.equal(s.summary.average_r,'0.4');assert.equal(s.summary.expectancy_r,'0.4');assert.equal(s.summary.win_rate,'40');assert.equal(s.summary.profit_factor,'2.333333333333');assert.equal(s.max_drawdown_r,'1');assert.deepEqual(s.equity.map(x=>x.value),['2','1','1','2.5','2']);assert.deepEqual(s.coverage,{measured:5,closed:6,price:4,reported:1,unknown:1,label:'5 of 6 closed trades'});assert.equal(s.current_streak,null);assert.equal(s.discipline.followed_pct,'66.6666666666');assert.equal(s.money[0].net_pnl,'43');assert.equal(s.money[0].count,2);assert.equal(s.histogram.reduce((n,x)=>n+x.count,0),5);
});
test('hand group A [2,-1] is 50% / .5R; filters and money currencies remain separate',()=>{const s=getStats(fixture,{strategy_name:'A'});assert.equal(s.summary.win_rate,'50');assert.equal(s.summary.expectancy_r,'0.5');assert.equal(s.summary.count,2);assert.equal(s.scatter.length,2);assert.equal(s.discipline.followed_pct,'50');const m=getStats([...fixture,{...fixture[0],id:'GBP',currency:'GBP'}]);assert.equal(m.money.length,2);});
test('rolling20 stays unavailable below20; exact full window has its own sample count',()=>{assert.equal(getStats(fixture).rolling.length,0);const t=getStats(Array.from({length:20},(_,i)=>({...base,id:String(i),closed_at:`2026-12-${String(i+1).padStart(2,'0')}T10:00:00Z`})));assert.equal(t.rolling.length,1);assert.equal(t.rolling[0].average_r,'2');assert.equal(t.rolling[0].win_rate,'100');assert.equal(t.summary.profit_factor,null);assert.equal(t.max_drawdown_r,'0');});
