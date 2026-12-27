"use client";
import { useState } from "react";
import { activeOptionStrategies, underlyingOf } from "@/lib/options";
import { CORE_SYMBOLS, isCoreSymbol, normalizeTicker, watchlistSymbols } from "@/lib/watchlist";
import { OptionStrategies } from "./OptionStrategies";
import { ago, n, pct, pnlCls, type Row } from "./format";

const vol = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—"
  : Number(v) >= 1e9 ? `${(Number(v) / 1e9).toFixed(2)}B` : Number(v) >= 1e6 ? `${(Number(v) / 1e6).toFixed(2)}M`
  : Number(v) >= 1e3 ? `${(Number(v) / 1e3).toFixed(1)}K` : String(v));
const obj = (v: unknown): Row | null => (typeof v === "string" ? (() => { try { return JSON.parse(v); } catch { return null; } })() : v && typeof v === "object" ? (v as Row) : null);
const levels = (xs: unknown) => (Array.isArray(xs) && xs.length ? xs.map((x) => n(x)).join(", ") : "—");

export function MarketView({ rows, watchlist = [...CORE_SYMBOLS], positions = [], openPositions = [] }:
  { rows: Row[]; watchlist?: string[]; positions?: Row[]; openPositions?: Row[] }) {
  const [list, setList] = useState<string[]>(watchlistSymbols([...watchlist, ...rows.map((r) => String(r.symbol))].map((symbol) => ({ symbol }))));
  const [sel, setSel] = useState<string>("SPY");
  const [input, setInput] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const m = rows.find((r) => r.symbol === sel);
  const macd = obj(m?.macd);
  const kl = obj(m?.key_levels);
  const opts = activeOptionStrategies(positions, openPositions);
  const forSel = opts.filter((p) => underlyingOf(p) === sel);

  async function call(method: "POST" | "DELETE", symbol: string) {
    setBusy(true); setErr(null);
    try {
      const res = await fetch(method === "DELETE" ? `/api/watchlist?symbol=${encodeURIComponent(symbol)}` : "/api/watchlist", {
        method, headers: { "content-type": "application/json" }, credentials: "same-origin",
        body: method === "POST" ? JSON.stringify({ symbol, added_by: "dashboard" }) : undefined,
      });
      const j = await res.json().catch(() => ({}));
      if (!res.ok) { setErr(j.error ?? `Request failed (${res.status})`); return; }
      if (Array.isArray(j.symbols)) setList(j.symbols);
      if (method === "POST") { setSel(symbol); setInput(""); } else if (sel === symbol) setSel("SPY");
    } catch { setErr("Network error"); } finally { setBusy(false); }
  }
  const add = (e: React.FormEvent) => {
    e.preventDefault();
    const s = normalizeTicker(input);
    if (!s) { setErr("Enter a ticker like NVDA or BRK.B"); return; }
    void call("POST", s);
  };

  return (
    <section className="card" id="market"><h2>Market</h2>
      <div className="seg">{list.map((s) => (
        <span key={s} style={{ display: "inline-flex" }}>
          <button className={s === sel ? "on" : ""} onClick={() => setSel(s)}>{s}</button>
          {!isCoreSymbol(s) && <button aria-label={`Remove ${s}`} title={`Remove ${s}`} disabled={busy} onClick={() => void call("DELETE", s)}>×</button>}
        </span>))}
        <form onSubmit={add} style={{ display: "inline-flex", gap: 4 }}>
          <input value={input} onChange={(e) => setInput(e.target.value.toUpperCase())} placeholder="Add ticker" maxLength={10} style={{ width: 100 }} aria-label="Add ticker" />
          <button type="submit" disabled={busy || !input.trim()}>Add Ticker</button>
        </form></div>
      {err && <div className="down" role="alert">{err}</div>}
      {!m ? <div className="banner">No {sel} quote yet. It appears after the watcher&apos;s next quote or last-close seed.</div> : (
        <div className="grid">
          <div><small className="dim">Price</small><b className={m.vwap !== null && m.vwap !== undefined && Number(m.price) >= Number(m.vwap) ? "up" : m.vwap != null ? "down" : ""}>{n(m.price)}</b></div>
          <div><small className="dim">Day change</small><b className={pnlCls(m.day_change)}>{m.day_change == null ? "—" : `${Number(m.day_change) > 0 ? "+" : ""}${n(m.day_change)}`} ({pct(m.day_change_pct)})</b></div>
          <div><small className="dim">Day H / L</small><b>{n(m.day_high)} / {n(m.day_low)}</b></div>
          <div><small className="dim">Volume</small><b>{vol(m.volume)}</b></div>
          <div><small className="dim">VWAP</small><b>{n(m.vwap)}</b></div>
          <div><small className="dim">ORB H / L</small><b>{n(m.orb_high)} / {n(m.orb_low)}</b></div>
          <div><small className="dim">EMA 9 / 20</small><b>{n(m.ema9)} / {n(m.ema20)}</b></div>
          <div><small className="dim">RSI 14</small><b className={m.rsi_14 == null ? "" : Number(m.rsi_14) >= 70 ? "down" : Number(m.rsi_14) <= 30 ? "up" : ""}>{n(m.rsi_14, 1)}</b></div>
          <div><small className="dim">MACD line / signal / hist</small><b>{macd ? <>{n(macd.line)} / {n(macd.signal)} / <span className={pnlCls(macd.histogram)}>{n(macd.histogram)}</span></> : "—"}</b></div>
          <div><small className="dim">Trend strength</small><b>{m.trend_strength == null ? "—" : `${n(m.trend_strength, 0)}/100`}</b></div>
          <div><small className="dim">Support</small><b className="up">{levels(kl?.support)}</b></div>
          <div><small className="dim">Resistance</small><b className="down">{levels(kl?.resistance)}</b></div>
          <div><small className="dim">RVOL</small><b>{m.rvol == null ? "—" : `${n(m.rvol, 1)}x`}</b></div>
          <div><small className="dim">ATR</small><b>{n(m.atr)}</b></div>
          <div><small className="dim">Regime</small><b>{m.regime ?? "—"}</b></div>
          <div><small className="dim">Updated</small><b>{ago(m.updated_at)}</b></div>
        </div>)}
      {opts.length > 0 && (<>
        <h3>Options on {sel}</h3>
        <OptionStrategies items={forSel} empty={`No active option strategies on ${sel}.`} />
        {forSel.length < opts.length && (<><h3>All active option strategies</h3><OptionStrategies items={opts.filter((p) => underlyingOf(p) !== sel)} /></>)}
      </>)}
    </section>
  );
}
