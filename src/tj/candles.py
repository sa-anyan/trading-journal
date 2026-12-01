"""Parse OHLC candle exports (TradingView, broker CSV) for import_market_candles.

Times are converted to UTC with an explicit offset before they leave the app,
so the database never guesses a timezone. Invalid rows are reported, never
repaired: a candle whose high is below its open is a data error, not a value
to clamp.
"""

from __future__ import annotations

import io

import pandas as pd

ALIASES = {
    "ts": ["time", "timestamp", "date", "datetime", "date_time", "open_time", "gmt time", "local time"],
    "open": ["open", "o"], "high": ["high", "h"], "low": ["low", "l"], "close": ["close", "c"],
    "volume": ["volume", "vol", "v", "tick_volume", "tickvol"],
}


def _find(cols, names):
    low = {c.lower().strip(): c for c in cols}
    for n in names:
        if n in low:
            return low[n]
    return None


def parse_candles(data: bytes | str, source_timezone: str = "UTC") -> dict:
    text = data.decode("utf-8-sig") if isinstance(data, bytes) else data
    df = pd.read_csv(io.StringIO(text), sep=None, engine="python")
    cols = {k: _find(df.columns, v) for k, v in ALIASES.items()}
    missing = [k for k in ("ts", "open", "high", "low", "close") if not cols[k]]
    if missing:
        return {"candles": [], "errors": [f"Missing column(s): {', '.join(missing)}"], "rows": len(df)}

    raw_ts = df[cols["ts"]]
    if pd.api.types.is_numeric_dtype(raw_ts):
        unit = "ms" if raw_ts.abs().max() > 1e11 else "s"
        ts = pd.to_datetime(raw_ts, unit=unit, utc=True)
    else:
        ts = pd.to_datetime(raw_ts, errors="coerce", utc=False)
        if getattr(ts.dt, "tz", None) is None:
            ts = ts.dt.tz_localize(source_timezone, ambiguous="NaT", nonexistent="NaT")
        ts = ts.dt.tz_convert("UTC")

    out, errors = [], []
    for i, row in df.iterrows():
        try:
            o, h, l, c = (float(row[cols[k]]) for k in ("open", "high", "low", "close"))
        except (TypeError, ValueError):
            errors.append(f"row {i + 2}: non-numeric price")
            continue
        if pd.isna(ts.iloc[i]):
            errors.append(f"row {i + 2}: unreadable or ambiguous time")
            continue
        if not (h >= max(o, c) and l <= min(o, c) and l > 0):
            errors.append(f"row {i + 2}: invalid OHLC (high {h}, low {l}, open {o}, close {c})")
            continue
        candle = {"ts": ts.iloc[i].isoformat(), "open": o, "high": h, "low": l, "close": c}
        if cols["volume"] and pd.notna(row[cols["volume"]]):
            candle["volume"] = float(row[cols["volume"]])
        out.append(candle)
    seen, dupes = set(), 0
    unique = []
    for c in out:
        if c["ts"] in seen:
            dupes += 1
            continue
        seen.add(c["ts"])
        unique.append(c)
    if dupes:
        errors.append(f"{dupes} duplicate timestamps skipped")
    unique.sort(key=lambda c: c["ts"])
    return {"candles": unique, "errors": errors, "rows": len(df)}
