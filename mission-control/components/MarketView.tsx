"use client";
import { useState } from "react";
import { ago, n, type Row } from "./format";

export function MarketView({ rows }: { rows: Row[] }) {
  const syms = rows.map((r) => String(r.symbol));
  const [sel, setSel] = useState<string>(syms.includes("SPY") ? "SPY" : syms.includes("QQQ") ? "QQQ" : syms[0] ?? "SPY");
  const m = rows.find((r) => r.symbol === sel);
  return (
    <section className="card" id="market"><h2>Market</h2>
      <div className="seg">{(syms.length ? syms : ["SPY", "QQQ"]).map((s) => (
        <button key={s} className={s === sel ? "on" : ""} onClick={() => setSel(s)}>{s}</button>))}</div>
      {!m ? <div className="banner">No {sel} quote yet. It appears after the watcher's next quote or last-close seed.</div> : (
        <div className="grid">
          <div><small className="dim">Price</small><b className={m.vwap !== null && Number(m.price) >= Number(m.vwap) ? "up" : m.vwap !== null ? "down" : ""}>{n(m.price)}</b></div>
          <div><small className="dim">VWAP</small><b>{n(m.vwap)}</b></div>
          <div><small className="dim">ORB H / L</small><b>{n(m.orb_high)} / {n(m.orb_low)}</b></div>
          <div><small className="dim">EMA 9 / 20</small><b>{n(m.ema9)} / {n(m.ema20)}</b></div>
          <div><small className="dim">RVOL</small><b>{m.rvol === null ? "—" : `${n(m.rvol, 1)}x`}</b></div>
          <div><small className="dim">ATR</small><b>{n(m.atr)}</b></div>
          <div><small className="dim">Regime</small><b>{m.regime ?? "—"}</b></div>
          <div><small className="dim">Updated</small><b>{ago(m.updated_at)}</b></div>
        </div>)}
    </section>
  );
}
