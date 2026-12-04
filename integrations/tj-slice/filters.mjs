export const facetKeys=['strategy_name','instrument','asset_class','setup_type','status','outcome','session'];
export const filterSchema={type:'object',properties:Object.fromEntries([...facetKeys,'tag','q','from','to'].map(k=>[k,{type:'string',maxLength:k==='q'?500:200}])),additionalProperties:false};
export function normalizeFilters(input={}){const result={};for(const [key,value] of Object.entries(input)){if(!(key in filterSchema.properties)||typeof value!=='string'||value.length>filterSchema.properties[key].maxLength)throw Error('Invalid filter');if(value.trim())result[key]=value.trim();}for(const key of ['from','to'])if(result[key]&&(!/^\d{4}-\d{2}-\d{2}$/.test(result[key])||new Date(result[key]).toISOString().slice(0,10)!==result[key]))throw Error('Invalid date filter');if(result.from&&result.to&&result.from>result.to)throw Error('Start date follows end date');return result;}
export function londonDay(value){if(!value||!Number.isFinite(Date.parse(value)))return null;const p=new Intl.DateTimeFormat('en-GB',{timeZone:'Europe/London',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date(value));return ['year','month','day'].map(k=>p.find(x=>x.type===k).value).join('-');}
export function filterTrades(items,input={}){const f=normalizeFilters(input);return items.filter(t=>{
 if(facetKeys.some(k=>f[k]&&(t[k]||'Unknown')!==f[k]))return false;
 if(f.tag&&!(t.tags||[]).includes(f.tag))return false;
 const day=londonDay(t.opened_at);if((f.from||f.to)&&(!day||(f.from&&day<f.from)||(f.to&&day>f.to)))return false;
 if(f.q){const hay=[t.instrument,t.strategy_name,t.setup_type,t.user_note_raw,...(t.user_note_simple||[]),...(t.ai_note_simple||[]),t.lesson,...(t.timeline||[]).map(e=>JSON.stringify(e.payload?.card?.changes||{}))].join(' ').normalize('NFKC').toLowerCase();if(!hay.includes(f.q.normalize('NFKC').toLowerCase()))return false;}
 return true;
 });}
export function facets(items){return Object.fromEntries([...facetKeys,'tag'].map(k=>[k,[...new Set(items.flatMap(t=>k==='tag'?t.tags||[]:[t[k]||'Unknown']))].sort()]));}
