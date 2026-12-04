export interface TJCard {version:number;request_id:string;title:string;status:'Idea'|'Active'|'Closed'|'Cancelled'|'Missed';trade_taken:boolean;instrument:string|null;asset_class:string;direction:string;strategy:{id:string|null;name:string;version:string;original_explanation:string|null;proposed:boolean}|null;setup_type:string;analysis_timeframe:string|null;entry_timeframe:string|null;session:string;entry:string|null;stop:string|null;targets:string[];exit:string|null;opened_at:string|null;closed_at:string|null;outcome?:string;reported_r?:string|null;pnl?:string|null;costs?:string|null;currency?:string|null;user_note_raw:string;user_note_simple:string[];ai_note_simple:string[];tags:string[];confidence:number|null;planned_rr:string|null;drawing:{basis:string;direction:string;entry:string|null;stop:string|null;targets:string[]};image_refs:Array<{file_id:string;file_name:string|null;mime_type:string|null;status:string}>;}
export interface TJContext {owner_id:string;strategies?:Array<{id:string;name:string;version?:string}>;[key:string]:unknown;}
export const tools:Array<{name:string;description:string;inputSchema:Record<string,unknown>;annotations:Record<string,unknown>;_meta?:Record<string,unknown>}>;
export const inputSchema:Record<string,unknown>;
export function normalizeSymbol(value:unknown):string|null;
export function validateTool(name:string,args:unknown):void;
export function draftEntry(input:unknown,context:TJContext,options:{secret:string;now?:number}):{card:TJCard;draft_token:string;markdown:string;saved:false;environment:'development'};
export function verifyDraft(token:string,owner:string,secret:string,now?:number):TJCard;
export function renderMarkdown(card:TJCard):string;
export function signedCard(card:any,owner_id:string,secret:string,now?:number):any;
