"use client";
import { useMemo, useState } from "react";
import { downloadPng, maskUsd, renderCardPng, type CardLine } from "@/lib/pngCard";
import { n, pct, pnlCls, usd, type Row } from "./format";

export function recapLines(t: Row, masked: boolean): CardLine[] {
  const pnl = Number(t.pnl), basis = Math.abs(Number(t.entry_price) * Number(t.qty ?? 1) * (/option|call|put|spread/i.test(String(t.instrument_type ?? t.strategy ?? "")) ? 100 : 1));
  const ret = Number.isFinite(pnl) && basis > 0 ? (pnl / basis) * 100 : null;
  const risk = Number(t.risk_usd ?? t.max_loss); const rm = t.r_multiple != null ? Number(t.r_multiple) : Number.isFinite(pnl) && risk > 0 ? pnl / risk : null;
  return [
    { label: "Result", value: t.outcome === "win" || pnl > 0 ? "WIN" : t.outcome === "loss" || pnl < 0 ? "LOSS" : String(t.outcome ?? "—").toUpperCase(), tone: pnl > 0 ? "up" : pnl < 0 ? "down" : undefined },
    { label: "Return", value: ret == null ? "—" : pct(ret), tone: (ret ?? 0) >= 0 ? "up" : "down" },
    { label: "R-multiple", value: rm == null || !Number.isFinite(rm) ? "—" : `${rm >= 0 ? "+" : ""}${n(rm)}R` },
    { label: "P&L", value: maskUsd(Number.isFinite(pnl) ? usd(pnl) : "—", masked), tone: pnl >= 0 ? "up" : "down" },
    { label: "Strategy", value: String(t.strategy ?? "—") },
    { label: "Date", value: t.closed_at ? new Date(t.closed_at).toLocaleDateString("en-US", { timeZone: "America/New_York" }) : "—", tone: "dim" },
  ];
}

/** One-tap recap card for the latest closed trade, exportable as PNG with optional $ masking. */
export function TradeRecapCard({ trades }: { trades: Row[] }) {
  const closed = useMemo(() => (trades ?? []).filter((t) => t.closed_at && t.pnl != null).sort((a, b) => Date.parse(b.closed_at) - Date.parse(a.closed_at)), [trades]);
  const [i, setI] = useState(0); const [masked, setMasked] = useState(true);
  const t = closed[i];
  return <section className="card" id="trade-recap"><h2>Trade Recap Card</h2>
    {!t ? <div className="banner">No closed trades yet</div> : <>
      <div className="row small"><select aria-label="Trade" value={i} onChange={(e) => setI(Number(e.target.value))}>{closed.slice(0, 30).map((c, k) => <option key={c.id ?? k} value={k}>{c.symbol} · {c.strategy ?? "—"} · {new Date(c.closed_at).toLocaleDateString("en-US")}</option>)}</select>
        <label className="small"><input type="checkbox" checked={masked} onChange={(e) => setMasked(e.target.checked)} /> Mask $</label></div>
      <div className="recap-card"><b className="sym">{t.symbol}</b>{recapLines(t, masked).map((l) => <div className="row" key={l.label}><small className="dim">{l.label}</small><b className={l.tone === "up" ? "up" : l.tone === "down" ? "down" : pnlCls(0)}>{l.value}</b></div>)}</div>
      <button type="button" onClick={() => downloadPng(renderCardPng(`${t.symbol} trade recap`, String(t.strategy ?? ""), recapLines(t, masked)), `alena-trade-${t.symbol}-${String(t.closed_at).slice(0, 10)}.png`)}>Download PNG</button>
    </>}
  </section>;
}
