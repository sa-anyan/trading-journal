import type {TradeList} from './trades';
export function apiOrigin(){const raw=process.env.NEXT_PUBLIC_TJ_API_URL;if(!raw)return typeof window!=='undefined'?window.location.origin:null;try{const url=new URL(raw);if(url.protocol!=='https:'&&!(url.protocol==='http:'&&['localhost','127.0.0.1'].includes(url.hostname)))return null;return url.origin;}catch{return null;}}
export async function loadTrades(origin:string,token:string,signal?:AbortSignal,filters:Record<string,string>={}):Promise<TradeList>{
 const response=await fetch(origin+'/api/trades?'+new URLSearchParams(filters).toString(),{headers:{Authorization:'Bearer '+token},cache:'no-store',signal});
 if(!response.ok){if(response.status===401)throw new Error('Your session has expired. Sign out and sign in again.');if(response.status===403)throw new Error('This account is not connected to the development journal yet. Use the development connector setup instructions.');throw new Error('Your trades could not be loaded. Refresh to try again.');}
 const data:unknown=await response.json();
 if(!data||typeof data!=='object'||!('items'in data)||!Array.isArray(data.items)||!('environment'in data)||data.environment!=='development')throw new Error('The development journal returned an unexpected response. No records were changed.');
 if(data.items.some(item=>!item||typeof item!=='object'||typeof item.id!=='string'||typeof item.case_id!=='string'||typeof item.status!=='string'||['targets','user_note_simple','ai_note_simple'].some(key=>item[key]!==undefined&&item[key]!==null&&(!Array.isArray(item[key])||item[key].some((value:unknown)=>typeof value!=='string')))))throw new Error('A development record has an unsupported format. No records were changed.');
 return data as TradeList;
}
