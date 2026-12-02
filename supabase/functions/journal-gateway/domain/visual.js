export function validateSchematic(spec, verifiedMarketData = false) {
  if (!spec || !['conceptual','schematic','approximate','calibrated','verified_ohlc'].includes(spec.basis)) throw new Error('Explicit chart basis is required');
  if (spec.basis === 'verified_ohlc' && !verifiedMarketData) throw new Error('Verified OHLC charts require an authorised market-data provider');
  function points(items, min = 2) {
    if (!Array.isArray(items) || items.length < min || items.length > 1000) throw new Error('Expected a bounded point list');
    let last = -Infinity;
    for (const p of items) {
      if (!Array.isArray(p) || p.length !== 2 || !p.every(v => typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= 1) || p[0] < last) throw new Error('Schematic points must be ordered normalised x/y pairs');
      last = p[0];
    }
    return items;
  }
  if (spec.candles && spec.basis !== 'verified_ohlc') throw new Error('Image-derived schematics cannot contain fabricated candles');
  if (spec.basis === 'calibrated' && (!spec.calibration?.price_min || !spec.calibration?.price_max || !spec.calibration?.time_start || !spec.calibration?.time_end)) throw new Error('Calibrated reconstruction needs explicit axes');
  const trendlines = (spec.trendlines || []).map(line => ({ label: String(line.label || '').slice(0,200), timeframe: String(line.timeframe || 'unknown').slice(0,30), points: points(line.points) }));
  if (trendlines.length > 100) throw new Error('Too many trendlines');
  const markers = (spec.markers || []).map(m => ({ label: String(m.label || '').slice(0,200), type: String(m.type || 'observation'), point: points([m.point],1)[0] }));
  const zones = (spec.zones || []).map(z => ({ label: String(z.label || '').slice(0,200), corners: points(z.corners) }));
  if (markers.length > 100 || zones.length > 100) throw new Error('Too many annotations');
  return { basis: spec.basis, visible_timeframe: String(spec.visible_timeframe || 'unknown'),
    price_path: points(spec.price_path), trendlines, markers, zones,
    scenarios: (spec.scenarios || []).slice(0,20).map(s => ({ name: String(s.name || ''), trigger: String(s.trigger || ''), invalidation: String(s.invalidation || ''), uncertainty: String(s.uncertainty || '') })),
    calibration: spec.calibration || null, original_asset_id: spec.original_asset_id || null,
    label: spec.basis === 'calibrated' ? 'Calibrated from supplied axes; intermediate path remains approximate' : 'AI schematic — not verified historical OHLC',
  };
}
