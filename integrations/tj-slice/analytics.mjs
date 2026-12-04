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
