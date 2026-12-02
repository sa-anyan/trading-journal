// Provider boundary: callers cannot turn arbitrary URLs into server-side fetches.
// No provider or licensing entitlement is assumed from an instrument symbol.
export class MarketDataProvider {
  async candles(_request) { return {available:false,reason:'No authorised market-data provider is configured',required:['provider connection','instrument/feed mapping','timeframe','timezone-qualified window','licensing entitlement']}; }
  async specifications(_request) { return {available:false,reason:'Register broker-specific, effective-dated instrument specifications'}; }
}
export function normalizeInstrument(symbol, specifications = []) {
  const key=String(symbol||'').trim().toUpperCase();
  if(!key)return {symbol:null,status:'unknown',candidates:[]};
  const candidates=specifications.filter(s=>s.symbol.toUpperCase()===key||(s.aliases||[]).some(a=>a.toUpperCase()===key));
  return {symbol:candidates.length===1?candidates[0].symbol:key,status:candidates.length===1?'matched':candidates.length?'ambiguous':'unverified_symbol',candidates};
}
