// Chart reconstruction spec (version 1) and its validator.
//
// ChatGPT describes what it sees as structured geometry; T-Journal renders it.
// Coordinates are normalised to [0, 1] (x: left -> right, y: bottom -> top)
// unless the spec is calibrated or built from verified market data, in which
// case y may be a price and x an ISO time. Screenshots alone never yield
// candles: inventing OHLC values and labelling them real is rejected.
//
// Keep identical in both shared/ directories (checked by tests).

export const ACCURACY_CLASSES = ['conceptual_schematic', 'approximate_from_image', 'calibrated', 'verified_market_data'];
export const MARKER_KINDS = ['breakout', 'retest', 'rejection', 'market_structure_shift', 'liquidity_sweep', 'entry', 'exit',
  'stop_hit', 'target_hit', 'event', 'note'];
export const ZONE_KINDS = ['support', 'resistance', 'supply', 'demand', 'liquidity', 'fair_value_gap', 'order_block', 'range', 'other'];
export const LEVEL_KINDS = ['support', 'resistance', 'level', 'liquidity', 'stop', 'target', 'entry'];
export const TIMEFRAME_STYLES = ['1d', '4h', '1h', '15m', '5m', '3m', '1m', 'unknown'];

const isNum = v => typeof v === 'number' && Number.isFinite(v);

export function validateChartSpec(spec) {
  const errors = [];
  const warnings = [];
  const err = (path, msg) => errors.push(`${path}: ${msg}`);
  if (!spec || typeof spec !== 'object' || Array.isArray(spec)) return { valid: false, errors: ['spec must be an object'], warnings };
  const cls = spec.accuracy_class;
  if (!ACCURACY_CLASSES.includes(cls)) err('accuracy_class', `must be one of ${ACCURACY_CLASSES.join(', ')}`);
  if (spec.spec_version !== undefined && spec.spec_version !== 1) err('spec_version', 'only version 1 is supported');
  const priceAxis = cls === 'calibrated' || cls === 'verified_market_data';
  const yAxis = spec.axes?.y || (priceAxis ? 'price' : 'normalised');
  const xAxis = spec.axes?.x || 'normalised';
  if (!['normalised', 'price'].includes(yAxis)) err('axes.y', 'must be normalised or price');
  if (!['normalised', 'time'].includes(xAxis)) err('axes.x', 'must be normalised or time');
  if (yAxis === 'price' && !priceAxis) err('axes.y', 'a price axis requires a calibrated or verified_market_data reconstruction');
  if (xAxis === 'time' && cls !== 'verified_market_data' && !(spec.calibration?.time_points?.length >= 2)) {
    err('axes.x', 'a time axis requires verified market data or at least two time calibration points');
  }

  const checkY = (v, path) => {
    if (!isNum(v)) return err(path, 'must be a number');
    if (yAxis === 'normalised' && (v < 0 || v > 1)) err(path, 'normalised y must be within [0, 1]');
    if (yAxis === 'price' && v <= 0) err(path, 'price must be positive');
  };
  const checkX = (v, path) => {
    if (xAxis === 'time') { if (typeof v !== 'string' || !Number.isFinite(Date.parse(v))) err(path, 'must be an ISO time'); return; }
    if (!isNum(v) || v < 0 || v > 1) err(path, 'normalised x must be within [0, 1]');
  };
  const checkPoint = (p, path) => {
    if (!Array.isArray(p) || p.length !== 2) return err(path, 'points are [x, y]');
    checkX(p[0], `${path}[0]`); checkY(p[1], `${path}[1]`);
  };
  const arr = (key, max) => {
    const v = spec[key];
    if (v === undefined) return [];
    if (!Array.isArray(v)) { err(key, 'must be an array'); return []; }
    if (v.length > max) err(key, `at most ${max} items`);
    return v.slice(0, max);
  };
  const ids = new Set();
  const uniqueId = (item, path) => {
    if (item.id === undefined) return;
    if (typeof item.id !== 'string' || !item.id) err(`${path}.id`, 'must be a non-empty string');
    else if (ids.has(item.id)) err(`${path}.id`, `duplicate id ${item.id}`);
    else ids.add(item.id);
  };

  if (cls === 'calibrated') {
    const pts = spec.calibration?.price_points;
    if (!Array.isArray(pts) || pts.length < 2) err('calibration.price_points', 'at least two {y_norm, price} points read from the price axis');
    else pts.forEach((p, i) => { if (!isNum(p?.y_norm) || p.y_norm < 0 || p.y_norm > 1 || !isNum(p?.price) || p.price <= 0) err(`calibration.price_points[${i}]`, 'needs y_norm in [0,1] and a positive price'); });
  }
  if (cls === 'verified_market_data') {
    const ds = spec.data_source;
    if (!ds || typeof ds !== 'object' || !ds.provider || !ds.symbol || !ds.timeframe || !ds.from || !ds.to) {
      err('data_source', 'verified_market_data needs {provider, symbol, timeframe, from, to} of stored candles');
    }
  }
  if (spec.candles !== undefined) {
    if (cls !== 'verified_market_data') err('candles', 'candles may only appear in verified_market_data reconstructions; use price_path for schematic shapes');
    else arr('candles', 5000).forEach((c, i) => {
      if (![c?.o, c?.h, c?.l, c?.c].every(isNum) || c.h < Math.max(c.o, c.c) || c.l > Math.min(c.o, c.c)) err(`candles[${i}]`, 'invalid OHLC');
    });
  }

  const path = arr('price_path', 2000);
  if (path.length === 1) err('price_path', 'needs at least two points');
  path.forEach((p, i) => checkPoint(p, `price_path[${i}]`));
  if (path.length > 1 && xAxis === 'normalised') {
    for (let i = 1; i < path.length; i++) if (isNum(path[i][0]) && isNum(path[i - 1][0]) && path[i][0] < path[i - 1][0]) { err(`price_path[${i}]`, 'x must not decrease'); break; }
  }

  arr('trendlines', 50).forEach((t, i) => {
    const p = `trendlines[${i}]`;
    uniqueId(t, p);
    if (typeof t?.origin_timeframe !== 'string' || !t.origin_timeframe) err(`${p}.origin_timeframe`, 'required; use "unknown" when the chart does not establish it');
    else if (t.origin_timeframe === 'unknown') warnings.push(`${p}: origin timeframe unknown (rendered in the neutral style; ask the user)`);
    if (!Array.isArray(t?.points) || t.points.length < 2) err(`${p}.points`, 'needs two or more anchor points');
    else t.points.forEach((q, j) => checkPoint(q, `${p}.points[${j}]`));
  });
  arr('levels', 100).forEach((l, i) => {
    const p = `levels[${i}]`; uniqueId(l, p);
    if (l?.kind !== undefined && !LEVEL_KINDS.includes(l.kind)) err(`${p}.kind`, `one of ${LEVEL_KINDS.join(', ')}`);
    checkY(l?.y, `${p}.y`);
  });
  arr('zones', 50).forEach((z, i) => {
    const p = `zones[${i}]`; uniqueId(z, p);
    if (z?.kind !== undefined && !ZONE_KINDS.includes(z.kind)) err(`${p}.kind`, `one of ${ZONE_KINDS.join(', ')}`);
    checkY(z?.y0, `${p}.y0`); checkY(z?.y1, `${p}.y1`);
    if (z?.x0 !== undefined) checkX(z.x0, `${p}.x0`);
    if (z?.x1 !== undefined) checkX(z.x1, `${p}.x1`);
  });
  arr('markers', 100).forEach((m, i) => {
    const p = `markers[${i}]`; uniqueId(m, p);
    if (!MARKER_KINDS.includes(m?.kind)) err(`${p}.kind`, `one of ${MARKER_KINDS.join(', ')}`);
    checkX(m?.x, `${p}.x`); checkY(m?.y, `${p}.y`);
  });
  arr('positions', 10).forEach((q, i) => {
    const p = `positions[${i}]`; uniqueId(q, p);
    if (!['long', 'short'].includes(q?.direction)) err(`${p}.direction`, 'long or short');
    if (!['planned', 'actual', 'hypothetical'].includes(q?.basis)) err(`${p}.basis`, 'planned, actual or hypothetical (a drawing on a chart is planned/hypothetical, not actual)');
    ['entry', 'stop'].forEach(k => checkY(q?.[k], `${p}.${k}`));
    if (q?.target !== undefined) checkY(q.target, `${p}.target`);
    const s = q?.direction === 'long' ? 1 : -1;
    if (isNum(q?.entry) && isNum(q?.stop) && s * (q.entry - q.stop) <= 0) err(`${p}.stop`, 'stop must be on the loss side of entry');
    if (isNum(q?.entry) && isNum(q?.target) && s * (q.target - q.entry) <= 0) err(`${p}.target`, 'target must be on the profit side of entry');
    if (q?.x0 !== undefined) checkX(q.x0, `${p}.x0`);
    if (q?.x1 !== undefined) checkX(q.x1, `${p}.x1`);
  });
  arr('annotations', 100).forEach((a, i) => {
    if (typeof a?.text !== 'string' || a.text.length > 500) err(`annotations[${i}].text`, 'string up to 500 characters');
    checkX(a?.x, `annotations[${i}].x`); checkY(a?.y, `annotations[${i}].y`);
  });
  arr('arrows', 50).forEach((a, i) => { checkPoint(a?.from, `arrows[${i}].from`); checkPoint(a?.to, `arrows[${i}].to`); });
  arr('scenarios', 12).forEach((sc, i) => {
    const p = `scenarios[${i}]`; uniqueId(sc, p);
    if (!['long', 'short', 'neutral'].includes(sc?.direction)) err(`${p}.direction`, 'long, short or neutral');
    if (!Array.isArray(sc?.path) || sc.path.length < 2) err(`${p}.path`, 'needs two or more points');
    else sc.path.forEach((q, j) => checkPoint(q, `${p}.path[${j}]`));
  });
  if (!path.length && !(spec.trendlines?.length) && !(spec.levels?.length) && !(spec.candles?.length)) {
    warnings.push('Nothing to draw: add a price_path, trendlines, levels or candles.');
  }
  if (cls === 'approximate_from_image') warnings.push('Approximate reconstruction: shapes follow the image; values are not market data.');
  if (cls === 'conceptual_schematic') warnings.push('Conceptual schematic: illustrates structure only.');
  if (JSON.stringify(spec).length > 400000) err('spec', 'too large');
  return { valid: errors.length === 0, errors, warnings, accuracy_class: cls };
}
