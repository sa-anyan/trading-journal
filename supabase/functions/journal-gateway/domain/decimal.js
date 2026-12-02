// Fixed-point decimal arithmetic: twelve decimal places, never binary floats.
// Inputs beyond that precision are rejected. Division truncation is disclosed.
const SCALE = 1000000000000n;
export class Decimal {
  constructor(value, raw = false) {
    if (raw) { this.value = value; return; }
    if (value instanceof Decimal) { this.value = value.value; return; }
    const text = String(value);
    if (!/^-?\d+(\.\d{1,12})?$/.test(text)) throw new Error('Expected a finite decimal with at most twelve fractional digits');
    const negative = text.startsWith('-');
    const [whole, part = ''] = text.replace('-', '').split('.');
    this.value = (BigInt(whole) * SCALE + BigInt(part.padEnd(12, '0'))) * (negative ? -1n : 1n);
  }
  add(v) { return new Decimal(this.value + dec(v).value, true); }
  sub(v) { return new Decimal(this.value - dec(v).value, true); }
  mul(v) { return new Decimal(this.value * dec(v).value / SCALE, true); }
  div(v) { if (dec(v).value === 0n) throw new Error('Zero denominator'); return new Decimal(this.value * SCALE / dec(v).value, true); }
  abs() { return new Decimal(this.value < 0n ? -this.value : this.value, true); }
  cmp(v) { return this.value < dec(v).value ? -1 : this.value > dec(v).value ? 1 : 0; }
  toString() {
    const magnitude = this.value < 0n ? -this.value : this.value;
    const fraction = String(magnitude % SCALE).padStart(12, '0').replace(/0+$/, '');
    return `${this.value < 0n ? '-' : ''}${magnitude / SCALE}${fraction ? '.' + fraction : ''}`;
  }
  toJSON() { return this.toString(); }
}
export const dec = v => new Decimal(v);
export const sum = values => values.reduce((a, b) => a.add(b), dec('0'));
export const known = v => v !== null && v !== undefined && v !== '';
export function positive(v, label = 'value') { const x = dec(v); if (x.cmp('0') <= 0) throw new Error(`${label} must be positive`); return x; }
