// Statistical estimators use floating point; monetary accounting remains decimal.
export function riskStatistics({returns,values_r=[],frequency_label,risk_free_per_period,annual_periods,seed=42,simulations=1000,ruin_threshold_r}) {
  if(!Array.isArray(returns)||returns.length<30)return {available:false,sample_size:returns?.length||0,reason:'At least 30 explicitly defined periodic returns are required'};
  if(!frequency_label)throw new Error('Return frequency must be explicit');
  const values=returns.map(Number);if(values.some(v=>!Number.isFinite(v)||v<=-1))throw new Error('Returns must be finite fractional values greater than -1');
  let mean=0,m2=0,count=0;
  for(const value of values){count++;const delta=value-mean;mean+=delta/count;m2+=delta*(value-mean);}
  const sd=Math.sqrt(Math.max(0,m2/(values.length-1)));
  const rf=risk_free_per_period===undefined?null:Number(risk_free_per_period);
  if(rf!==null&&!Number.isFinite(rf))throw new Error('Invalid risk-free return');
  const downside=rf===null?null:Math.sqrt(values.reduce((a,b)=>a+Math.min(0,b-rf)**2,0)/values.length);
  const factor=annual_periods===undefined?1:Math.sqrt(annual_periods);
  if(!Number.isFinite(factor)||factor<=0)throw new Error('Annualisation factor must be positive');
  let wealth=1,peak=1,maxDD=0;for(const r of values){wealth*=1+r;peak=Math.max(peak,wealth);maxDD=Math.min(maxDD,wealth/peak-1);}
  const result={available:true,sample_size:values.length,frequency_label,annualisation:annual_periods??null,mean_return:mean,
    sharpe:rf!==null&&sd>0?(mean-rf)/sd*factor:null,sortino:rf!==null&&downside>0?(mean-rf)/downside*factor:null,
    max_return_series_drawdown:maxDD,calmar:annual_periods&&maxDD<0?(wealth**(annual_periods/values.length)-1)/Math.abs(maxDD):null,
    unavailable_reasons:{sharpe:rf===null?'Risk-free return was not supplied':sd===0?'Return variance is zero':null,sortino:rf===null?'Risk-free return was not supplied':downside===0?'No observed downside deviation':null,calmar:!annual_periods?'Annualisation was not supplied':maxDD===0?'No observed drawdown':null},
    warnings:['Estimates depend on return frequency, sample selection and independence; they do not establish a validated edge'],monte_carlo:null};
  if(values_r.length>=30){
    const rs=values_r.map(Number);if(rs.some(v=>!Number.isFinite(v)))throw new Error('R observations must be finite');
    let state=seed>>>0;const random=()=>{state=(Math.imul(1664525,state)+1013904223)>>>0;return state/4294967296;};
    const dd=[],streaks=[];let ruins=0;const n=Math.min(simulations,2000);
    if(!Number.isInteger(n)||n<100)throw new Error('Use 100–2000 simulation paths');
    if(ruin_threshold_r!==undefined&&Number(ruin_threshold_r)<=0)throw new Error('Ruin threshold must be positive');
    for(let i=0;i<n;i++){let eq=0,p=0,d=0,s=0,m=0,ruined=false;for(let j=0;j<rs.length;j++){const v=rs[Math.floor(random()*rs.length)];eq+=v;p=Math.max(p,eq);d=Math.min(d,eq-p);s=v<0?s+1:0;m=Math.max(m,s);if(ruin_threshold_r!==undefined&&eq<=-Number(ruin_threshold_r))ruined=true;}dd.push(d);streaks.push(m);if(ruined)ruins++;}
    dd.sort((a,b)=>a-b);streaks.sort((a,b)=>a-b);
    result.monte_carlo={seed,simulations:n,horizon_trades:rs.length,drawdown_r_p05:dd[Math.floor(n*.05)],losing_streak_p95:streaks[Math.floor(n*.95)],estimated_ruin_probability:ruin_threshold_r===undefined?null:ruins/n,assumption:'IID empirical resampling; unobserved tail events and dependence are not modelled'};
  }
  return result;
}
