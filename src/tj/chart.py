"""Render a stored chart reconstruction spec (version 1) with Plotly.

The spec is produced by ChatGPT and validated by shared/chart.js before it is
stored. The figure always states its accuracy class: a schematic is drawn
without price ticks, so it cannot be mistaken for market data.
"""

from __future__ import annotations

import plotly.graph_objects as go

# Trendline colour = the timeframe the line was drawn on (its origin), not the
# timeframe the screenshot shows.
TIMEFRAME_COLOURS = {
    "1d": "#7c3aed", "4h": "#2563eb", "1h": "#0891b2", "15m": "#16a34a",
    "5m": "#ca8a04", "3m": "#ea580c", "1m": "#dc2626", "unknown": "#94a3b8",
}
ACCURACY_LABELS = {
    "conceptual_schematic": "Conceptual schematic: structure only, not prices",
    "approximate_from_image": "Approximate from image: shapes follow the screenshot, values are not market data",
    "calibrated": "Calibrated: prices read from at least two axis labels",
    "verified_market_data": "Verified market data: drawn from stored candles",
}
ZONE_COLOURS = {"support": "#16a34a", "demand": "#16a34a", "resistance": "#dc2626", "supply": "#dc2626",
                "liquidity": "#7c3aed", "fair_value_gap": "#0ea5e9", "order_block": "#f59e0b", "range": "#64748b"}


def _xy(points):
    return [p[0] for p in points], [p[1] for p in points]


THEMES = {
    "dark": {"ink": "#F5F0E6", "muted": "#94A3B8", "bg": "#091827", "grid": "#20364C", "label_bg": "rgba(9,24,39,0.75)"},
    "light": {"ink": "#0f172a", "muted": "#475569", "bg": "white", "grid": "#e2e8f0", "label_bg": "rgba(255,255,255,0.7)"},
}


def render_spec(spec: dict, title: str | None = None, height: int = 460, theme: str = "dark") -> go.Figure:
    th = THEMES[theme]
    cls = spec.get("accuracy_class", "conceptual_schematic")
    price_axis = cls in ("calibrated", "verified_market_data")
    fig = go.Figure()

    if spec.get("candles"):
        cs = spec["candles"]
        xs = [c.get("t", i) for i, c in enumerate(cs)]
        fig.add_trace(go.Candlestick(x=xs, open=[c["o"] for c in cs], high=[c["h"] for c in cs],
                                     low=[c["l"] for c in cs], close=[c["c"] for c in cs], name="candles",
                                     showlegend=False))
    if spec.get("price_path"):
        x, y = _xy(spec["price_path"])
        fig.add_trace(go.Scatter(x=x, y=y, mode="lines", name="price path",
                                 line=dict(color=th["ink"], width=2), hoverinfo="skip"))

    seen_tf = set()
    for t in spec.get("trendlines", []):
        tf = t.get("origin_timeframe") or "unknown"
        colour = TIMEFRAME_COLOURS.get(tf, TIMEFRAME_COLOURS["unknown"])
        x, y = _xy(t["points"])
        fig.add_trace(go.Scatter(x=x, y=y, mode="lines", name=f"{tf} trendline", legendgroup=tf,
                                 showlegend=tf not in seen_tf,
                                 line=dict(color=colour, width=2.5, dash="dash" if tf == "unknown" else "solid"),
                                 hovertext=t.get("label") or t.get("id"), hoverinfo="text"))
        seen_tf.add(tf)

    for lv in spec.get("levels", []):
        fig.add_hline(y=lv["y"], line=dict(color=th["muted"], width=1, dash="dot"),
                      annotation_text=lv.get("label") or lv.get("kind", ""), annotation_position="right")
    for z in spec.get("zones", []):
        colour = ZONE_COLOURS.get(z.get("kind"), "#64748b")
        fig.add_shape(type="rect", x0=z.get("x0", 0), x1=z.get("x1", 1), y0=z["y0"], y1=z["y1"],
                      fillcolor=colour, opacity=0.12, line_width=0, layer="below")
    for p in spec.get("positions", []):
        dashed = p.get("basis") != "actual"
        x0, x1 = p.get("x0", 0.7), p.get("x1", 0.95)
        fig.add_shape(type="rect", x0=x0, x1=x1, y0=p["entry"], y1=p["stop"], fillcolor="#dc2626", opacity=0.15,
                      line=dict(color="#dc2626", dash="dash" if dashed else "solid"))
        if p.get("target") is not None:
            fig.add_shape(type="rect", x0=x0, x1=x1, y0=p["entry"], y1=p["target"], fillcolor="#16a34a",
                          opacity=0.15, line=dict(color="#16a34a", dash="dash" if dashed else "solid"))
        fig.add_annotation(x=x0, y=p["entry"], text=f"{p.get('basis', 'planned')} {p['direction']}",
                           showarrow=False, xanchor="left", yanchor="bottom", font=dict(size=11, color=th["ink"]))
    for sc in spec.get("scenarios", []):
        x, y = _xy(sc["path"])
        colour = {"long": "#16a34a", "short": "#dc2626"}.get(sc.get("direction"), "#64748b")
        fig.add_trace(go.Scatter(x=x, y=y, mode="lines", name=f"scenario {sc.get('id', '')}".strip(),
                                 line=dict(color=colour, width=1.5, dash="dot")))
    for m in spec.get("markers", []):
        fig.add_trace(go.Scatter(x=[m["x"]], y=[m["y"]], mode="markers+text", text=[m.get("label") or m["kind"]],
                                 textposition="top center", showlegend=False,
                                 marker=dict(size=9, color=th["ink"], symbol="diamond")))
    for a in spec.get("arrows", []):
        fig.add_annotation(x=a["to"][0], y=a["to"][1], ax=a["from"][0], ay=a["from"][1], xref="x", yref="y",
                           axref="x", ayref="y", showarrow=True, arrowhead=3, arrowcolor=th["muted"])
    for a in spec.get("annotations", []):
        fig.add_annotation(x=a["x"], y=a["y"], text=a["text"], showarrow=False, font=dict(size=11, color=th["ink"]),
                           bgcolor=th["label_bg"])

    fig.update_layout(
        title=dict(text=(title + "<br>" if title else "") + f"<sup>{ACCURACY_LABELS.get(cls, cls)}</sup>"),
        height=height, margin=dict(l=20, r=20, t=70, b=20), plot_bgcolor=th["bg"], paper_bgcolor=th["bg"], font=dict(color=th["ink"]),
        legend=dict(orientation="h", y=-0.08), xaxis_rangeslider_visible=False,
    )
    fig.update_xaxes(showgrid=False, showticklabels=bool(spec.get("axes", {}).get("x") == "time"))
    fig.update_yaxes(showgrid=price_axis, gridcolor=th["grid"], showticklabels=price_axis,
                     title="price" if price_axis else None)
    return fig
