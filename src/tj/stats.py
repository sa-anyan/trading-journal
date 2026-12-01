"""Resampling statistics for the Research Lab.

These are simulations over the user's *recorded* R-multiples. They assume
trades are independent and that the future resembles the sample, which is
rarely exactly true; every result carries that caveat and its sample size.
Point statistics (win rate, expectancy, drawdown of the actual sequence) come
from the database, not from here.
"""

from __future__ import annotations

import numpy as np

CAVEAT = ("Simulation over your recorded trades. Assumes trades are independent and that the future "
          "resembles this sample. It is not a forecast.")


def _clean(values) -> np.ndarray:
    a = np.asarray([v for v in values if v is not None], dtype=float)
    return a[np.isfinite(a)]


def bootstrap_mean_ci(values, n_boot: int = 5000, alpha: float = 0.05, seed: int = 7) -> dict:
    """Percentile bootstrap confidence interval for the mean (e.g. expectancy in R)."""
    x = _clean(values)
    if x.size < 2:
        return {"n": int(x.size), "mean": float(x.mean()) if x.size else None, "low": None, "high": None,
                "note": "At least two trades are needed for an interval."}
    rng = np.random.default_rng(seed)
    means = rng.choice(x, size=(n_boot, x.size), replace=True).mean(axis=1)
    lo, hi = np.quantile(means, [alpha / 2, 1 - alpha / 2])
    return {"n": int(x.size), "mean": float(x.mean()), "low": float(lo), "high": float(hi),
            "probability_mean_above_zero": float((means > 0).mean()),
            "method": f"percentile bootstrap, {n_boot} resamples, {int((1 - alpha) * 100)}%"}


def max_drawdown(path: np.ndarray) -> float:
    """Largest peak-to-trough fall of a cumulative path that starts at zero."""
    eq = np.concatenate([[0.0], np.cumsum(path)])
    return float(np.max(np.maximum.accumulate(eq) - eq))


def monte_carlo(r_values, horizon: int = 100, sims: int = 5000, seed: int = 7) -> dict:
    """Distribution of total R and max drawdown (in R) over the next `horizon` trades."""
    x = _clean(r_values)
    if x.size < 5:
        return {"n": int(x.size), "note": "At least five trades with realised R are needed."}
    rng = np.random.default_rng(seed)
    paths = rng.choice(x, size=(sims, horizon), replace=True)
    totals = paths.sum(axis=1)
    eq = np.concatenate([np.zeros((sims, 1)), np.cumsum(paths, axis=1)], axis=1)
    dds = (np.maximum.accumulate(eq, axis=1) - eq).max(axis=1)
    q = [0.05, 0.25, 0.5, 0.75, 0.95]
    streak = np.array([_longest_losing_streak(p) for p in paths[: min(sims, 2000)]])
    return {
        "n": int(x.size), "horizon": horizon, "simulations": sims,
        "total_r_percentiles": dict(zip(["p5", "p25", "p50", "p75", "p95"], map(float, np.quantile(totals, q)))),
        "max_drawdown_r_percentiles": dict(zip(["p5", "p25", "p50", "p75", "p95"], map(float, np.quantile(dds, q)))),
        "probability_total_negative": float((totals < 0).mean()),
        "losing_streak_p95": int(np.quantile(streak, 0.95)),
        "caveat": CAVEAT,
    }


def risk_of_ruin(r_values, risk_fraction: float, ruin_drawdown: float, horizon: int = 250,
                 sims: int = 5000, seed: int = 7) -> dict:
    """Share of simulated paths whose equity falls by `ruin_drawdown` (e.g. 0.10 for a 10%
    prop-firm limit) at some point, risking `risk_fraction` of current equity per trade."""
    x = _clean(r_values)
    if x.size < 5:
        return {"n": int(x.size), "note": "At least five trades with realised R are needed."}
    if not (0 < risk_fraction < 1 and 0 < ruin_drawdown < 1):
        raise ValueError("risk_fraction and ruin_drawdown must be between 0 and 1")
    rng = np.random.default_rng(seed)
    paths = rng.choice(x, size=(sims, horizon), replace=True)
    growth = np.clip(1 + risk_fraction * paths, 0, None)
    equity = np.cumprod(growth, axis=1)
    ruined = (equity <= 1 - ruin_drawdown).any(axis=1)
    return {"n": int(x.size), "risk_fraction": risk_fraction, "ruin_drawdown": ruin_drawdown,
            "horizon": horizon, "simulations": sims, "probability_of_ruin": float(ruined.mean()),
            "caveat": CAVEAT + " Drawdown is measured from the starting balance (static), not trailing."}


def _longest_losing_streak(path) -> int:
    best = cur = 0
    for v in path:
        cur = cur + 1 if v < 0 else 0
        best = max(best, cur)
    return best


def equity_curve(values) -> dict:
    x = _clean(values)
    cum = np.cumsum(x) if x.size else np.array([])
    return {"cumulative": cum.tolist(), "max_drawdown": max_drawdown(x) if x.size else 0.0}
