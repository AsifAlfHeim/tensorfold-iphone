"use client";
import { SPLIT_LAYOUTS, splitLayoutLabel, expectedMoveLabel } from "@/lib/round10";
import { useEffect, useMemo, useRef, useState } from "react";
import { computeExpectedMove, EXPECTED_MOVE_SYMBOLS, type ExpectedMove } from "@/lib/expectedMove";
import { n, pct, pnlCls, type Row } from "./format";

type Bar = { ts: string; close: number; high: number; low: number };
const W = 360, H = 150, PAD = { l: 4, r: 52, t: 8, b: 14 };
export const DEFAULT_SPLIT = ["SPY", "QQQ", "NVDA", "TSLA"];

/** Nearest bar index to a timestamp (synced crosshair across panes). */
export function nearestIndex(bars: { ts: string }[], t: number | null) {
  if (t == null || !bars.length) return null;
  let best = 0; for (let i = 1; i < bars.length; i++) if (Math.abs(Date.parse(bars[i].ts) - t) < Math.abs(Date.parse(bars[best].ts) - t)) best = i;
  return best;
}
export const expectedMoveFor = (sym: string, rows: Row[], vix: number | null): ExpectedMove | null => {
  if (!EXPECTED_MOVE_SYMBOLS.includes(sym)) return null;
  const r = rows.find((x) => String(x.symbol).toUpperCase() === sym);
  return r ? computeExpectedMove({ symbol: sym, price: r.price, atmIv: r.atm_iv ?? r.iv, straddle: r.atm_straddle, vix }) : null;
};

function Pane({ symbol, cursor, onCursor, em }: { symbol: string; cursor: number | null; onCursor: (t: number | null) => void; em: ExpectedMove | null }) {
  const [bars, setBars] = useState<Bar[]>([]); const [err, setErr] = useState<string | null>(null);
  const ref = useRef<SVGSVGElement | null>(null);
  useEffect(() => {
    let live = true;
    const load = () => fetch(`/api/market/bars?symbol=${encodeURIComponent(symbol)}&range=1d`, { cache: "no-store" }).then(async (r) => { const j = await r.json().catch(() => null); if (!live) return; if (!r.ok || !j?.bars) setErr(j?.error ?? `Unavailable (${r.status})`); else { setBars(j.bars); setErr(null); } }).catch(() => live && setErr("Network error"));
    void load(); const id = setInterval(() => { if (!document.hidden) void load(); }, 60000); return () => { live = false; clearInterval(id); };
  }, [symbol]);
  const geo = useMemo(() => {
    if (!bars.length) return null;
    let lo = Math.min(...bars.map((b) => b.low)), hi = Math.max(...bars.map((b) => b.high));
    if (em) { const sp = hi - lo || hi * 0.01; if (em.upper <= hi + sp) hi = Math.max(hi, em.upper); if (em.lower >= lo - sp) lo = Math.min(lo, em.lower); }
    const pad = (hi - lo) * 0.05 || 1; lo -= pad; hi += pad;
    const x = (i: number) => PAD.l + (bars.length === 1 ? 0.5 : i / (bars.length - 1)) * (W - PAD.l - PAD.r);
    const y = (v: number) => PAD.t + (1 - (v - lo) / (hi - lo)) * (H - PAD.t - PAD.b);
    return { x, y, lo, hi, d: bars.map((b, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(b.close).toFixed(1)}`).join("") };
  }, [bars, em]);
  const hi = nearestIndex(bars, cursor), hb = hi == null ? null : bars[hi], last = bars[bars.length - 1], first = bars[0];
  const shown = hb ?? last, ch = shown && first ? shown.close - first.close : null;
  const move = (cx: number) => { const el = ref.current; if (!el || !geo || bars.length < 2) return; const r = el.getBoundingClientRect(); const px = ((cx - r.left) / r.width) * W;
    const i = Math.max(0, Math.min(bars.length - 1, Math.round(((px - PAD.l) / (W - PAD.l - PAD.r)) * (bars.length - 1)))); onCursor(Date.parse(bars[i].ts)); };
  const band = (v: number, label: string) => geo && v >= geo.lo && v <= geo.hi ? <g key={label}><line x1={PAD.l} x2={W - PAD.r} y1={geo.y(v)} y2={geo.y(v)} stroke="#c4b5fd" strokeDasharray="3 3" /><text x={W - PAD.r + 3} y={geo.y(v) + 3} fontSize={9} fill="#c4b5fd">{label}</text></g> : null;
  return <div className="split-pane">
    <div className="row small"><b className="sym">{symbol}</b><small className="dim">1D</small><span>{n(shown?.close)} <span className={pnlCls(ch)}>{ch == null || !first ? "" : pct((ch / first.close) * 100) + " session"}</span></span></div>
    {em && <small className="chip em-chip">{expectedMoveLabel(em)}</small>}
    {err && !bars.length ? <div className="banner">{err}</div> : !geo ? <div className="banner">Loading {symbol}…</div> :
      <svg ref={ref} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label={`${symbol} intraday chart`} onMouseMove={(e) => move(e.clientX)} onMouseLeave={() => onCursor(null)} onTouchMove={(e) => move(e.touches[0].clientX)} onTouchEnd={() => onCursor(null)}>
        {em && band(em.upper, "+1σ")}{em && band(em.lower, "-1σ")}
        <path d={geo.d} fill="none" stroke={(last?.close ?? 0) >= (first?.close ?? 0) ? "#34d399" : "#f87171"} strokeWidth={1.6} />
        {hb && hi != null && <g><line x1={geo.x(hi)} x2={geo.x(hi)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" /><circle cx={geo.x(hi)} cy={geo.y(hb.close)} r={3} fill="#e8e8ec" /></g>}
      </svg>}
  </div>;
}

/** 2-up / 4-up live chart grid with synced crosshair readout. */
export function MultiChartSplitView({ rows = [], watchlist = [], vix = null }: { rows?: Row[]; watchlist?: string[]; vix?: number | null }) {
  const [layout, setLayout] = useState<1 | 2 | 4>(2);
  const pool = useMemo(() => [...new Set([...DEFAULT_SPLIT, ...watchlist.filter((s) => s !== "VIX")])], [watchlist]);
  const [syms, setSyms] = useState<string[]>(DEFAULT_SPLIT);
  const [cursor, setCursor] = useState<number | null>(null);
  const [focus, setFocus] = useState(0);
  const shown = syms.slice(0, layout);
  return <section className="card" id="split"><h2>Multi-Chart Split View</h2>
    <div className="row small"><div className="seg compact">{SPLIT_LAYOUTS.map((k) => <button key={k} type="button" className={layout === k ? "on" : ""} onClick={() => setLayout(k)}>{splitLayoutLabel(k)}</button>)}</div><span className="chip dim">1D · 5m</span>
      <span className="dim">{cursor == null ? "Hover to sync crosshair" : `Crosshair ${new Date(cursor).toLocaleTimeString("en-US", { timeZone: "America/New_York", hour: "numeric", minute: "2-digit" })} ET`}</span></div>
    <div className="split-pick seg compact">{shown.map((s, i) => <select key={i} aria-label={`Pane ${i + 1} symbol`} value={s} onChange={(e) => setSyms((x) => x.map((v, j) => (j === i ? e.target.value : v)))}>{pool.map((p) => <option key={p}>{p}</option>)}</select>)}</div>
    <div className="split-tabs seg compact">{shown.map((s, i) => <button key={s + i} type="button" className={focus === i ? "on" : ""} onClick={() => setFocus(i)}>{s}</button>)}</div>
    <div className={`split-grid n${layout}`}>{shown.map((s, i) => <div key={s + i} className={focus === i ? "focus" : ""}><Pane symbol={s} cursor={cursor} onCursor={setCursor} em={expectedMoveFor(s, rows, vix)} /></div>)}</div>
  </section>;
}
