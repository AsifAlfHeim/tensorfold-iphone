"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { n, pct, pnlCls, type Row } from "./format";
import { PriceAlertsPanel, usePriceAlerts } from "./PriceAlertsPanel";

type Bar = { ts: string; open: number; high: number; low: number; close: number; volume: number; vwap: number | null; ema9: number | null; ema20: number | null; rsi14: number | null };
type Payload = { symbol: string; range: string; timeframe: string; source: string; bars: Bar[]; stats: Row; overlays: Row };
const RANGES = [["1d", "1D"], ["5d", "5D"], ["1m", "1M"]] as const;
const OVERLAYS = [["vwap", "VWAP"], ["ema9", "EMA 9"], ["ema20", "EMA 20"], ["orb", "ORB Band"], ["sr", "S/R Levels"], ["pos", "Position"], ["lower", "Volume / RSI"]] as const;
type OKey = (typeof OVERLAYS)[number][0];
const COL = { vwap: "#a78bfa", ema9: "#fbbf24", ema20: "#60a5fa", up: "#34d399", down: "#f87171" };
const W = 720, H = 260, LH = 90, PAD = { l: 8, r: 56, t: 10, b: 18 };

const vol = (v: number) => (v >= 1e9 ? `${(v / 1e9).toFixed(2)}B` : v >= 1e6 ? `${(v / 1e6).toFixed(2)}M` : v >= 1e3 ? `${(v / 1e3).toFixed(1)}K` : String(Math.round(v)));
const tsFmt = (iso: string, daily: boolean) => new Date(iso).toLocaleString("en-US", { timeZone: "America/New_York",
  ...(daily ? { month: "short", day: "numeric", year: "numeric" } : { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) });

/** Brokerage-style interactive price chart with indicator overlays and hover/touch scrubbing. */
export function MarketChart({ symbol }: { symbol: string }) {
  const [range, setRange] = useState<string>("1d");
  const [data, setData] = useState<Payload | null>(null);
  const [loading, setLoading] = useState(true);
  const [err, setErr] = useState<string | null>(null);
  const [on, setOn] = useState<Record<OKey, boolean>>({ vwap: true, ema9: true, ema20: false, orb: true, sr: true, pos: true, lower: true });
  const [hover, setHover] = useState<number | null>(null);
  const svgRef = useRef<SVGSVGElement | null>(null);
  const alertsApi = usePriceAlerts(symbol);
  const [pending, setPending] = useState<number | null>(null);
  useEffect(() => setPending(null), [symbol]);

  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const res = await fetch(`/api/market/bars?symbol=${encodeURIComponent(symbol)}&range=${range}`, { cache: "no-store", credentials: "same-origin" });
        const j = await res.json().catch(() => null);
        if (!live) return;
        if (!res.ok || !j) { setErr(j?.error ?? `Chart unavailable (${res.status})`); return; }
        setData(j); setErr(null);
      } catch { if (live) setErr("Network error"); } finally { if (live) setLoading(false); }
    };
    setLoading(true); setHover(null); void load();
    const t = setInterval(load, range === "1d" ? 60000 : 300000);
    return () => { live = false; clearInterval(t); };
  }, [symbol, range]);

  const bars = data?.symbol === symbol ? data.bars : [];
  const ov = data?.overlays ?? {};
  const pos = on.pos ? ov.position : null;
  const geo = useMemo(() => {
    if (!bars.length) return null;
    const lv: number[] = [];
    for (const b of bars) { lv.push(b.high, b.low); if (on.vwap && b.vwap) lv.push(b.vwap); }
    const extra: number[] = [];
    if (on.orb && ov.orb_high) extra.push(ov.orb_high, ov.orb_low ?? ov.orb_high);
    if (pos) for (const k of ["entry", "target", "stop"]) if (pos[k] != null) extra.push(Number(pos[k]));
    let lo = Math.min(...lv), hi = Math.max(...lv);
    // Include far-off levels only if they are within 3% of visible range so the chart doesn't collapse.
    const span = Math.max(hi - lo, hi * 0.002);
    for (const e of extra) if (e >= lo - span * 0.6 && e <= hi + span * 0.6) { lo = Math.min(lo, e); hi = Math.max(hi, e); }
    const pad = (hi - lo) * 0.06 || 1; lo -= pad; hi += pad;
    const iw = W - PAD.l - PAD.r, ih = H - PAD.t - PAD.b;
    const x = (i: number) => PAD.l + (bars.length === 1 ? iw / 2 : (i / (bars.length - 1)) * iw);
    const y = (v: number) => PAD.t + (1 - (v - lo) / (hi - lo)) * ih;
    const line = (pick: (b: Bar) => number | null) => {
      let d = "", pen = false;
      bars.forEach((b, i) => { const v = pick(b); if (v === null || v === undefined) { pen = false; return; } d += `${pen ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)}`; pen = true; });
      return d;
    };
    const ticks = Array.from({ length: 5 }, (_, i) => lo + ((hi - lo) * i) / 4);
    return { x, y, lo, hi, line, ticks, iw };
  }, [bars, on.vwap, on.orb, ov.orb_high, ov.orb_low, pos]);

  const daily = data?.timeframe === "1d";
  const first = bars[0], last = bars[bars.length - 1];
  const hb = hover !== null ? bars[hover] : null;
  const shown = hb ?? last;
  const base = range === "1d" ? (data?.stats?.price != null && data?.stats?.day_change != null ? Number(data.stats.price) - Number(data.stats.day_change) : first?.open) : first?.open;
  const delta = shown && base ? shown.close - base : null;
  const deltaPct = delta !== null && base ? (delta / base) * 100 : null;
  const trendUp = (last && base ? last.close >= base : true);
  const stroke = trendUp ? COL.up : COL.down;

  const scrub = (clientX: number) => {
    const el = svgRef.current; if (!el || !bars.length || !geo) return;
    const rect = el.getBoundingClientRect();
    const px = ((clientX - rect.left) / rect.width) * W;
    const i = Math.round(((px - PAD.l) / geo.iw) * (bars.length - 1));
    setHover(Math.max(0, Math.min(bars.length - 1, i)));
  };

  const maxVol = Math.max(1, ...bars.map((b) => b.volume));
  const st = data?.stats ?? {};
  const hLine = (v: number | null | undefined, color: string, label: string, dash = "4 4") => {
    if (v === null || v === undefined || !geo || v < geo.lo || v > geo.hi) return null;
    const yy = geo.y(Number(v));
    return (<g key={label}><line x1={PAD.l} x2={W - PAD.r} y1={yy} y2={yy} stroke={color} strokeDasharray={dash} strokeWidth={1} opacity={0.85} />
      <text x={W - PAD.r + 4} y={yy + 3} fill={color} fontSize={10}>{label} {n(v)}</text></g>);
  };

  const pick = (clientY: number) => {
    const el = svgRef.current; if (!el || !geo) return;
    const rect = el.getBoundingClientRect();
    const py = ((clientY - rect.top) / rect.height) * H;
    const ih = H - PAD.t - PAD.b;
    if (py < PAD.t || py > H - PAD.b) return;
    setPending(Math.round((geo.lo + (1 - (py - PAD.t) / ih) * (geo.hi - geo.lo)) * 100) / 100);
  };
  const activeAlerts = alertsApi.alerts.filter((a) => a.active && !a.triggered_at);
  const curPx = last?.close ?? (st.price != null ? Number(st.price) : null);
  const alertLine = (v: number, key: string, label: string, opacity = 1) => {
    if (!geo || v < geo.lo || v > geo.hi) return null;
    const yy = geo.y(v);
    return (<g key={key} opacity={opacity} pointerEvents="none"><line x1={PAD.l} x2={W - PAD.r} y1={yy} y2={yy} stroke="#fbbf24" strokeDasharray="5 4" strokeWidth={1.3} />
      <rect x={W - PAD.r + 1} y={yy - 7} width={PAD.r - 2} height={14} rx={3} fill="#fbbf24" />
      <text x={W - PAD.r + 4} y={yy + 3.5} fill="#09090b" fontSize={10} fontWeight={700}>{label}{n(v)}</text></g>);
  };

  return (
    <div className="mchart">
      <div className="mc-head">
        <div>
          <div className="mc-price">{n(shown?.close ?? st.price)}</div>
          <div className={`mc-delta ${pnlCls(delta)}`}>{delta === null ? "—" : `${delta >= 0 ? "+" : ""}${n(delta)} (${pct(deltaPct)})`}
            <span className="dim"> {hb ? tsFmt(hb.ts, daily) + (daily ? "" : " ET") : range === "1d" ? "Today" : range === "5d" ? "Past 5 days" : "Past month"}</span></div>
        </div>
        <div className="seg compact">{RANGES.map(([k, l]) => <button key={k} className={k === range ? "on" : ""} onClick={() => setRange(k)}>{l}</button>)}</div>
      </div>
      <div className="pills">{OVERLAYS.map(([k, l]) => {
        const disabled = k === "pos" && !ov.position;
        return <button key={k} className={`pill ${on[k] && !disabled ? "on" : ""}`} disabled={disabled} title={disabled ? "No open position on this symbol" : l}
          onClick={() => setOn((s) => ({ ...s, [k]: !s[k] }))}>
          {k === "vwap" || k === "ema9" || k === "ema20" ? <i style={{ background: COL[k] }} /> : null}{l}</button>;
      })}</div>
      {err && !bars.length ? <div className="banner">{err}</div>
        : loading && !bars.length ? <div className="banner">Loading {symbol} chart…</div>
        : !bars.length || !geo ? <div className="banner">No bars for {symbol} yet.</div> : (<>
        <svg ref={svgRef} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label={`${symbol} price chart`}
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)}
          onTouchStart={(e) => scrub(e.touches[0].clientX)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)} onClick={(e) => pick(e.clientY)} style={{ cursor: "crosshair" }}>
          <defs><linearGradient id="mcfill" x1="0" x2="0" y1="0" y2="1"><stop offset="0%" stopColor={stroke} stopOpacity={0.22} /><stop offset="100%" stopColor={stroke} stopOpacity={0} /></linearGradient></defs>
          {geo.ticks.map((t) => <g key={t}><line x1={PAD.l} x2={W - PAD.r} y1={geo.y(t)} y2={geo.y(t)} stroke="#1c1c21" />
            <text x={W - PAD.r + 4} y={geo.y(t) + 3} fill="#5c5c66" fontSize={10}>{n(t)}</text></g>)}
          {on.orb && ov.orb_high != null && ov.orb_low != null && (
            <rect x={PAD.l} width={geo.iw} y={geo.y(Math.min(geo.hi, ov.orb_high))} height={Math.max(0, geo.y(Math.max(geo.lo, ov.orb_low)) - geo.y(Math.min(geo.hi, ov.orb_high)))} fill="#60a5fa" opacity={0.08} />)}
          {on.orb && hLine(ov.orb_high, "#60a5fa", "ORB H", "2 3")}
          {on.orb && hLine(ov.orb_low, "#60a5fa", "ORB L", "2 3")}
          {on.sr && (ov.support ?? []).map((v: number, i: number) => hLine(v, COL.up, `S${i + 1}`, "1 3"))}
          {on.sr && (ov.resistance ?? []).map((v: number, i: number) => hLine(v, COL.down, `R${i + 1}`, "1 3"))}
          {pos && hLine(pos.entry, "#e8e8ec", "Entry", "6 3")}
          {pos && hLine(pos.target, COL.up, "Target", "6 3")}
          {pos && hLine(pos.stop, COL.down, "Stop", "6 3")}
          <path d={`${geo.line((b) => b.close)}L${geo.x(bars.length - 1)},${H - PAD.b}L${geo.x(0)},${H - PAD.b}Z`} fill="url(#mcfill)" />
          <path d={geo.line((b) => b.close)} fill="none" stroke={stroke} strokeWidth={1.8} strokeLinejoin="round" />
          {on.vwap && <path d={geo.line((b) => b.vwap)} fill="none" stroke={COL.vwap} strokeWidth={1.2} />}
          {on.ema9 && <path d={geo.line((b) => b.ema9)} fill="none" stroke={COL.ema9} strokeWidth={1.1} />}
          {on.ema20 && <path d={geo.line((b) => b.ema20)} fill="none" stroke={COL.ema20} strokeWidth={1.1} />}
          {activeAlerts.map((a) => alertLine(Number(a.target_price), a.id, "🔔"))}
          {pending != null && alertLine(pending, "pending", "+", 0.6)}
          {hb && hover !== null && (<g>
            <line x1={geo.x(hover)} x2={geo.x(hover)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" strokeWidth={1} />
            <circle cx={geo.x(hover)} cy={geo.y(hb.close)} r={4} fill={stroke} stroke="#000" strokeWidth={1.5} /></g>)}
          <text x={PAD.l} y={H - 4} fill="#5c5c66" fontSize={10}>{tsFmt(first.ts, daily)}</text>
          <text x={W - PAD.r} y={H - 4} fill="#5c5c66" fontSize={10} textAnchor="end">{tsFmt(last.ts, daily)}</text>
        </svg>
        {hb && (<div className="mc-tip">
          <span>O <b>{n(hb.open)}</b></span><span>H <b>{n(hb.high)}</b></span><span>L <b>{n(hb.low)}</b></span><span>C <b>{n(hb.close)}</b></span>
          <span>Vol <b>{vol(hb.volume)}</b></span>
          {on.vwap && <span style={{ color: COL.vwap }}>VWAP <b>{n(hb.vwap)}</b></span>}
          {on.ema9 && <span style={{ color: COL.ema9 }}>EMA9 <b>{n(hb.ema9)}</b></span>}
          {on.ema20 && <span style={{ color: COL.ema20 }}>EMA20 <b>{n(hb.ema20)}</b></span>}
          <span>RSI <b>{n(hb.rsi14, 1)}</b></span></div>)}
        {on.lower && (<svg viewBox={`0 0 ${W} ${LH}`} className="mc-svg lower" aria-label="Volume and RSI"
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)}>
          {bars.map((b, i) => {
            const bw = Math.max(1, geo.iw / bars.length - 1), h = (b.volume / maxVol) * (LH - 20);
            return <rect key={b.ts} x={geo.x(i) - bw / 2} y={LH - 4 - h} width={bw} height={h} fill={b.close >= b.open ? COL.up : COL.down} opacity={hover === i ? 0.9 : 0.35} />;
          })}
          {[70, 30].map((lvl) => <g key={lvl}><line x1={PAD.l} x2={W - PAD.r} y1={4 + (1 - lvl / 100) * (LH - 8)} y2={4 + (1 - lvl / 100) * (LH - 8)} stroke="#5c5c66" strokeDasharray="3 3" />
            <text x={W - PAD.r + 4} y={4 + (1 - lvl / 100) * (LH - 8) + 3} fill="#5c5c66" fontSize={9}>{lvl}</text></g>)}
          <path d={(() => { let d = "", pen = false; bars.forEach((b, i) => { if (b.rsi14 == null) { pen = false; return; } d += `${pen ? "L" : "M"}${geo.x(i).toFixed(1)},${(4 + (1 - b.rsi14 / 100) * (LH - 8)).toFixed(1)}`; pen = true; }); return d; })()}
            fill="none" stroke="#e879f9" strokeWidth={1.2} />
          <text x={PAD.l + 2} y={11} fill="#8a8a94" fontSize={9}>VOL · RSI (14)</text>
          {hover !== null && <line x1={geo.x(hover)} x2={geo.x(hover)} y1={0} y2={LH} stroke="#8a8a94" />}
        </svg>)}
      </>)}
      <PriceAlertsPanel symbol={symbol} current={curPx} api={alertsApi} pending={pending} onClearPending={() => setPending(null)}
        levels={[{ key: "vwap", label: "VWAP", price: st.vwap ?? last?.vwap }, { key: "orbh", label: "ORB High", price: ov.orb_high }, { key: "orbl", label: "ORB Low", price: ov.orb_low },
          { key: "sup", label: "Support", price: Array.isArray(ov.support) ? ov.support[0] : null }, { key: "res", label: "Resistance", price: Array.isArray(ov.resistance) ? ov.resistance[0] : null }]} />
      <div className="statstrip">
        <div><small>Day change</small><b className={pnlCls(st.day_change)}>{st.day_change == null ? "—" : `${Number(st.day_change) >= 0 ? "+" : ""}${n(st.day_change)}`} <span>{pct(st.day_change_pct)}</span></b></div>
        <div><small>Day high</small><b>{n(st.day_high)}</b></div>
        <div><small>Day low</small><b>{n(st.day_low)}</b></div>
        <div><small>RVOL</small><b>{st.rvol == null ? "—" : `${n(st.rvol, 1)}x`}</b></div>
        <div><small>ATR</small><b>{n(st.atr)}</b></div>
        <div><small>VWAP</small><b>{n(st.vwap)}</b></div>
        <div><small>RSI 14</small><b className={st.rsi14 == null ? "" : Number(st.rsi14) >= 70 ? "down" : Number(st.rsi14) <= 30 ? "up" : ""}>{n(st.rsi14, 1)}</b></div>
      </div>
      {data && <div className="dim small mc-src">{data.timeframe} bars · {data.source === "yahoo" ? "Yahoo Finance (cached to Neon)" : data.source === "neon" ? "Neon" : "unavailable"}</div>}
    </div>
  );
}
