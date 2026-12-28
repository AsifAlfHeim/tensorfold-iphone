"use client";
import { useState } from "react";
import { WHAT_IF_MAX, WHAT_IF_MIN, WHAT_IF_PRESETS, methodLabel, projectWhatIf, type WhatIfInput } from "@/lib/whatIf";
import { pct, pnlCls, usd } from "./format";

/** -5%..+5% instant what-if with quick-tap presets. */
export function WhatIfSlider({ input, label = "What-if move" }: { input: WhatIfInput; label?: string }) {
  const [move, setMove] = useState(0);
  const r = projectWhatIf(input, move);
  return <div className="whatif">
    <div className="row small"><span className="dim">{label} · {methodLabel(r.method)}</span><b>{move > 0 ? "+" : ""}{move.toFixed(1)}%{r.newSpot != null ? ` → ${usd(r.newSpot)}` : ""}</b></div>
    <input type="range" min={WHAT_IF_MIN} max={WHAT_IF_MAX} step={0.1} value={move} aria-label={label} onChange={(e) => setMove(Number(e.target.value))} />
    <div className="seg compact">{WHAT_IF_PRESETS.map((p) => <button type="button" key={p} className={p === move ? "on" : ""} onClick={() => setMove(p)}>{p > 0 ? "+" : ""}{p}%</button>)}</div>
    {r.pnl == null ? <small className="dim">Projection unavailable · no live spot or Greeks</small> :
      <div className="row small"><span>Projected P&amp;L <b className={pnlCls(r.pnl)}>{r.pnl > 0 ? "+" : ""}{usd(r.pnl)}</b></span>
        <span className="dim">Position {r.pctOfPosition == null ? "—" : pct(r.pctOfPosition)} · Equity {r.pctOfEquity == null ? "—" : pct(r.pctOfEquity)}</span></div>}
  </div>;
}
