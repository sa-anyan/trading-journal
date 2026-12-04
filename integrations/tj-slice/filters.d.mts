export const facetKeys:string[];
export const filterSchema:any;
export function normalizeFilters(input?:any):Record<string,string>;
export function filterTrades(items:any[],input?:any):any[];
export function facets(items:any[]):Record<string,string[]>;
export function londonDay(value:any):string|null;
