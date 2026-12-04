import {dec,sum,known} from '../../supabase/functions/journal-gateway/domain/decimal.js';
import {plannedRisk} from '../../supabase/functions/journal-gateway/domain/finance.js';
export function enrichTrade(trade){
 let price_r=null,reported_r=null;
 if(trade.status==='Closed'){
  try{
   if(!['Long','Short'].includes(trade.direction))throw Error('Unknown direction');
   const distance=dec(plannedRisk({direction:trade.direction.toLowerCase(),entry:trade.entry,stop:trade.stop}).initial_risk_distance);
   let exit=trade.exit;
   if(trade.exits?.length){if(trade.exits.some(x=>!known(x.price)||dec(x.fraction).cmp('0')<=0)||sum(trade.exits.map(x=>x.fraction)).cmp('1')!==0)throw Error('Incomplete weighted exits');exit=sum(trade.exits.map(x=>dec(x.price).mul(x.fraction))).toString();}
   if(!known(exit)||dec(exit).cmp('0')<=0)throw Error('Unknown exit');
   price_r=dec(exit).sub(trade.entry).mul(trade.direction==='Long'?'1':'-1').div(distance).toString();
  }catch{}
  try{if(known(trade.reported_r))reported_r=dec(trade.reported_r).toString();}catch{}
 }
 const realised_r=price_r??reported_r,basis=price_r!==null?'R (price)':reported_r!==null?'R (reported)':null;
 const outcome=realised_r!==null?(dec(realised_r).cmp('0')>0?'Win':dec(realised_r).cmp('0')<0?'Loss':'Breakeven'):(trade.outcome||'Unknown');
 return {...trade,price_r,reported_r,realised_r,r_basis:basis,outcome};
}

import {filterTrades,londonDay} from './filters.mjs';
const mean=values=>values.length?sum(values).div(String(values.length)).toString():null;
const pct=(n,d)=>d?dec(String(n)).div(String(d)).mul('100').toString():null;
function aggregate(rows){const eligible=rows.filter(t=>t.status==='Closed'&&known(t.realised_r));const rs=eligible.map(t=>dec(t.realised_r));const wins=rs.filter(r=>r.cmp('0')>0),losses=rs.filter(r=>r.cmp('0')<0);const grossLoss=sum(losses).abs();return {count:eligible.length,closed:rows.filter(t=>t.status==='Closed').length,wins:wins.length,losses:losses.length,breakeven:rs.length-wins.length-losses.length,win_rate:pct(wins.length,rs.length),average_r:mean(rs),expectancy_r:mean(rs),total_r:rs.length?sum(rs).toString():null,profit_factor:grossLoss.cmp('0')>0?sum(wins).div(grossLoss).toString():null,profit_factor_reason:grossLoss.cmp('0')===0?'No observed R losses; undefined':null,warning:rs.length<20?`Only ${rs.length} measured trades — not yet meaningful`:null};}
function ordered(rows){return [...rows].sort((a,b)=>{const ad=a.closed_at&&Date.parse(a.closed_at),bd=b.closed_at&&Date.parse(b.closed_at);return (ad||Infinity)-(bd||Infinity)||String(a.id).localeCompare(String(b.id));});}
function curve(rows,value){let equity=dec('0'),peak=dec('0'),maxDD=dec('0');const points=ordered(rows).map((t,i)=>{equity=equity.add(value(t));if(equity.cmp(peak)>0)peak=equity;const drawdown=equity.sub(peak);if(drawdown.cmp(maxDD)<0)maxDD=drawdown;return {index:i+1,label:londonDay(t.closed_at)||`Undated ${i+1}`,id:t.id,value:equity.toString(),drawdown:drawdown.toString()};});return {points,max_drawdown:points.length?maxDD.abs().toString():null};}
export function getStats(input,filters={}){
 const rows=filterTrades(input.map(enrichTrade),filters),actual=rows.filter(t=>['Active','Closed'].includes(t.status)),closed=actual.filter(t=>t.status==='Closed'),eligible=closed.filter(t=>known(t.realised_r)),summary=aggregate(closed),sorted=ordered(eligible),equity=curve(eligible,t=>t.realised_r);
 const planned=closed.filter(t=>known(t.planned_rr)),paired=eligible.filter(t=>known(t.planned_rr));
 const breakdowns={};for(const key of ['strategy_name','instrument','setup_type','session','weekday']){const buckets=new Map();for(const t of closed){const group=key==='weekday'?(t.opened_at?new Intl.DateTimeFormat('en-GB',{timeZone:'Europe/London',weekday:'long'}).format(new Date(t.opened_at)):'Unknown'):(t[key]||'Unknown');if(!buckets.has(group))buckets.set(group,[]);buckets.get(group).push(t);}breakdowns[key]=[...buckets].sort(([a],[b])=>a.localeCompare(b)).map(([name,items])=>({name,...aggregate(items)}));}
 let streakCount=0,streakOutcome=null;for(const t of ordered(closed).reverse()){if(!known(t.realised_r))break;if(streakOutcome===null)streakOutcome=t.outcome;if(streakOutcome!==t.outcome)break;streakCount++;}
 const ranges=[['< −2',null,-2],['−2 to < −1',-2,-1],['−1 to < 0',-1,0],['0',0,0],['> 0 to < 1',0,1],['1 to < 2',1,2],['≥ 2',2,null]];
 const histogram=ranges.map(([label,lo,hi])=>({label,count:eligible.filter(t=>{const r=dec(t.realised_r);if(lo===0&&hi===0)return r.cmp('0')===0;if(lo===0)return r.cmp('0')>0&&r.cmp(String(hi))<0;return (lo===null||r.cmp(String(lo))>=0)&&(hi===null||r.cmp(String(hi))<0);}).length}));
 const rolling=sorted.slice(19).map((t,i)=>({index:i+20,label:londonDay(t.closed_at)||'Undated',...aggregate(sorted.slice(i,i+20))}));
 const monthlyBuckets=new Map();for(const t of closed){const month=londonDay(t.closed_at)?.slice(0,7)||'Unknown month';if(!monthlyBuckets.has(month))monthlyBuckets.set(month,[]);monthlyBuckets.get(month).push(t);}
 const monthly=[...monthlyBuckets].sort(([a],[b])=>a.localeCompare(b)).map(([month,list])=>({month,...aggregate(list)}));
 const behaviour=closed.filter(t=>(t.tags||[]).length),followed=behaviour.filter(t=>t.tags.includes('Followed plan'));
 const mistakes=[...new Set(closed.flatMap(t=>t.tags||[]))].filter(tag=>tag!=='Followed plan').map(tag=>({tag,frequency:closed.filter(t=>(t.tags||[]).includes(tag)).length,...aggregate(closed.filter(t=>(t.tags||[]).includes(tag)))})).sort((a,b)=>b.frequency-a.frequency||a.tag.localeCompare(b.tag));
 const money=new Map();for(const t of closed){if(!known(t.pnl)||!known(t.costs)||!t.currency)continue;try{const net=dec(t.pnl).sub(t.costs).toString();if(!money.has(t.currency))money.set(t.currency,[]);money.get(t.currency).push({...t,net});}catch{}}
 return {environment:'development',filters,total_trades:actual.length,ideas:rows.filter(t=>t.status==='Idea').length,synthetic_count:rows.filter(t=>t.synthetic).length,summary,
 coverage:{measured:eligible.length,closed:closed.length,price:eligible.filter(t=>t.r_basis==='R (price)').length,reported:eligible.filter(t=>t.r_basis==='R (reported)').length,unknown:closed.length-eligible.length,label:`${eligible.length} of ${closed.length} closed trades`},
 average_planned_rr:mean(planned.map(t=>t.planned_rr)),planned_coverage:{measured:planned.length,closed:closed.length},paired_coverage:{measured:paired.length,closed:closed.length},
 max_drawdown_r:equity.max_drawdown,current_streak:streakOutcome?`${streakCount} ${streakOutcome.toLowerCase()}`:null,
 equity:equity.points,order_basis:'Actual close time; undated closes last, ordered by case ID',undated:eligible.filter(t=>!t.closed_at).length,
 breakdowns,histogram,scatter:paired.map(t=>({id:t.id,x:t.planned_rr,y:t.realised_r,strategy:t.strategy_name||'Unknown',basis:t.r_basis})),rolling,monthly,
 discipline:{tagged:behaviour.length,closed:closed.length,followed:followed.length,followed_pct:pct(followed.length,behaviour.length),mistakes,warning:'Associations only; tags do not establish the cause of an R result. Untagged trades excluded from plan adherence.'},
 money:[...money].map(([currency,list])=>({currency,count:list.length,closed:closed.length,net_pnl:sum(list.map(t=>t.net)).toString(),equity:curve(list,t=>t.net).points})),
 warnings:[summary.warning,eligible.some(t=>!t.closed_at)?'Some close dates are unknown; undated results appear last.':null,rows.some(t=>t.synthetic)?'Includes labelled synthetic development fixtures.':null].filter(Boolean)};
}
