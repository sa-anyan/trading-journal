import { dec } from './decimal.js';
export function evaluateSetup(strategy, facts) {
 const definitions=strategy.rules?.conditions;
 if(!Array.isArray(definitions)||!definitions.length)return {strategy_id:strategy.id,status:'not_assessable',reason:'No agreed, deterministic rule conditions are defined; discretionary prose is not silently converted into numerical rules',rules:[]};
 const results=definitions.map(rule=>{
  const base={name:rule.name||rule.field,field:rule.field,required:rule.required!==false};
  if(rule.definition_status!=='agreed'||!['eq','gte','lte','in','present'].includes(rule.operator))return {...base,status:'not_assessable',reason:'Rule needs an agreed deterministic definition'};
  const fact=facts[rule.field];
  if(!fact||fact.value===null||fact.value===undefined)return {...base,status:'unknown',reason:'Required observation is unavailable'};
  if(!['user_confirmed','user_reported','broker_imported','market_data_derived','deterministically_calculated','screenshot_visible'].includes(fact.source))return {...base,status:'unknown',reason:'Inference or unspecified provenance cannot verify this rule'};
  let satisfied;
  try{
   if(rule.operator==='eq')satisfied=JSON.stringify(fact.value)===JSON.stringify(rule.value);
   if(rule.operator==='gte')satisfied=dec(fact.value).cmp(rule.value)>=0;
   if(rule.operator==='lte')satisfied=dec(fact.value).cmp(rule.value)<=0;
   if(rule.operator==='in')satisfied=Array.isArray(rule.value)&&rule.value.includes(fact.value);
   if(rule.operator==='present')satisfied=true;
  }catch{return {...base,status:'not_assessable',reason:'Fact and rule threshold have incompatible types'};}
  if(rule.exclusion)satisfied=!satisfied;
  return {...base,status:satisfied?'satisfied':'violated',source:fact.source};
 });
 const required=results.filter(r=>r.required);
 return {strategy_id:strategy.id,strategy_status:strategy.version_status,rules:results,
  status:required.some(r=>r.status==='violated')?'violated':required.some(r=>['unknown','not_assessable'].includes(r.status))?'unknown':'satisfied',
  provisional:strategy.version_status!=='locked',financial_performance_inclusion:false};
}
