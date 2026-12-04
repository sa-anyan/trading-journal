export type Trade={
 id:string;case_id:string;position_id?:string|null;revision?:number;
 synthetic?:boolean;stale?:boolean;updated_at?:string;created_at?:string;title?:string;
 timeline?:Array<{id:string;action:string;created_at:string;revision:number;payload:{card?:{changes?:Record<string,unknown>;user_note_raw?:string}}}>;
 outcome?:string;exit?:string;current_stop?:string;reported_r?:string;price_r?:string;realised_r?:string;r_basis?:string;lesson?:string;tags?:string[];confidence?:number;exits?:Array<{fraction:string;price:string}>;
 status:string;instrument?:string|null;asset_class?:string|null;direction?:string|null;
 strategy_name?:string|null;setup_type?:string|null;analysis_timeframe?:string|null;entry_timeframe?:string|null;session?:string|null;
 entry?:string|null;stop?:string|null;targets?:string[]|null;opened_at?:string|null;closed_at?:string|null;
 user_note_raw?:string|null;user_note_simple?:string[]|null;ai_note_simple?:string[]|null;
 drawing?:{basis?:string;entry?:string|null;stop?:string|null;targets?:string[]|null}|null;
 image_refs?:Array<{id?:string;object_path?:string;file_name?:string;filename?:string;image_url?:string;url?:string;status?:string}>;
};
export type TradeList={items:Trade[];environment:'development';facets?:Record<string,string[]>;filters?:Record<string,string>;next_offset?:number|null};
export const unknown=(value:unknown)=>value===null||value===undefined||value===''?'Unknown':String(value);
export function formatTime(value?:string|null){if(!value)return 'Unknown';const date=new Date(value);return Number.isNaN(date.getTime())?'Unknown':new Intl.DateTimeFormat('en-GB',{dateStyle:'medium',timeStyle:'short',timeZone:'Europe/London'}).format(date);}
export function safeImageUrl(value?:string){if(!value)return null;try{const url=new URL(value);return url.protocol==='https:'?url.href:null;}catch{return null;}}
