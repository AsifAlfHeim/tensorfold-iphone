"use client";
import { priceLabels, expectedMoveLabel } from "@/lib/round10";
import { metric } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { useEffect, useMemo, useRef, useState } from "react";
import { formatLabel, n, pct, pnlCls, type Row } from "./format";
import { PriceAlertsPanel, usePriceAlerts } from "./PriceAlertsPanel";
import { etDate, type TradeMarker } from "./tradeMarkers";
import { FlashValue, useSession } from "./LiveBits";
import { formatExpectedMove, type ExpectedMove } from "@/lib/expectedMove";

type Bar = { ts: string; open: number; high: number; low: number; close: number; volume: number; vwap: number | null; ema9: number | null; ema20: number | null; rsi14: number | null; session?: "pre" | "regular" | "post" | "overnight" };
type Payload = { symbol: string; range: string; timeframe: string; requested_timeframe?: string; source: string; fallback?: string | null; is_stale?: boolean; note?: string | null; bars: Bar[]; stats: Row; overlays: Row; currentSession?: string; extendedHours?: Row };
const RANGES = [["1d", "1D"], ["5d", "5D"], ["1m", "1M"]] as const;
const OVERLAYS = [["vwap", "VWAP"], ["ema9", "EMA 9"], ["ema20", "EMA 20"], ["orb", "ORB Band"], ["sr", "S/R Levels"], ["em", "Expected Move"], ["alerts", "Alerts"], ["pos", "Position"], ["lower", "Volume / RSI"]] as const;
type OKey = (typeof OVERLAYS)[number][0];
const COL = { vwap: "#a78bfa", ema9: "#fbbf24", ema20: "#60a5fa", up: "#34d399", down: "#f87171" };
const H = 260, LH = 90, PAD = { l: 8, r: 92, t: 10, b: 18 };

const SESS = { pre: ["PRE", "#60a5fa", 0.07], regular: ["RTH", "", 0], post: ["AH", "#a78bfa", 0.08], overnight: ["OVN", "#818cf8", 0.11] } as const;
/** Contiguous runs of bars sharing a session, for background shading. */
export function sessionBands(bars: { session?: string }[]) {
  const out: { session: keyof typeof SESS; from: number; to: number }[] = [];
  bars.forEach((b, i) => { const s = (b.session ?? "regular") as keyof typeof SESS; const last = out.at(-1);
    if (last && last.session === s && last.to === i - 1) last.to = i; else out.push({ session: s in SESS ? s : "regular", from: i, to: i }); });
  return out;
}
/** Sessions present in `bars`, in chronological first-seen order, for the compact legend. */
export const sessionsPresent = (bars: { session?: string }[]) => [...new Set(bars.map((b) => (b.session && b.session in SESS ? b.session : "regular")))] as (keyof typeof SESS)[];
function SessionLegend({ bars }: { bars: { session?: string }[] }) {
  const ss = sessionsPresent(bars);
  if (ss.length < 2 && ss[0] === "regular") return null;
  return <div className="mc-legend" aria-label="Session shading legend">{ss.map((k) => { const [lab, col] = SESS[k];
    return <span key={k}><i style={{ background: col || "var(--line)" }} />{lab}</span>; })}<span className="dim">ET</span></div>;
}
/** Index of the first bar at/after 3:20 PM ET on its session day, when present among intraday bars. */
export function flatIndex(bars: { ts: string }[]) {
  const et = (ts: string) => { const p = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "numeric", minute: "numeric", hourCycle: "h23" }).formatToParts(new Date(ts));
    return Number(p.find((x) => x.type === "hour")?.value) * 60 + Number(p.find((x) => x.type === "minute")?.value); };
  let last = -1;
  bars.forEach((b, i) => { const m = et(b.ts), pm = i ? et(bars[i - 1].ts) : -1; if (m >= 920 && m < 960 && (i === 0 || pm < 920 || pm > m)) last = i; });
  return last;
}
const vol = (v: number) => (!(v>0)?"—":v >= 1e9 ? `${(v / 1e9).toFixed(2)}B` : v >= 1e6 ? `${(v / 1e6).toFixed(2)}M` : v >= 1e3 ? `${(v / 1e3).toFixed(1)}K` : String(Math.round(v)));
const tsFmt = (iso: string, daily: boolean) => new Date(iso).toLocaleString("en-US", { timeZone: "America/New_York",
  ...(daily ? { month: "short", day: "numeric", year: "numeric" } : { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) });

/** Brokerage-style interactive price chart with indicator overlays and hover/touch scrubbing. */
const MK = { entry: { color: "#34d399", label: "Entry" }, trim: { color: "#22d3ee", label: "House-Money Trim" }, exit: { color: "#fbbf24", label: "Exit" } } as const;

export function MarketChart({ symbol, tradeMarkers = [], replayDate, onLatest, expectedMove }: {expectedMove?: ExpectedMove | null; onLatest?:(bar:Bar|null)=>void; symbol: string; tradeMarkers?: TradeMarker[]; replayDate?: string }) {
  const [W,setW]=useState(720);
  const frame=useRef<HTMLDivElement>(null);
  useEffect(()=>{
    const observer=new ResizeObserver(([entry])=>{if(entry.contentRect.width>0)setW(Math.max(315,Math.floor(entry.contentRect.width)))});
    if(frame.current)observer.observe(frame.current);return()=>observer.disconnect()
  },[]);
  const [range, setRange] = useState<string>("1d");
  const [showMarks, setShowMarks] = useState(true);
  const [mSel, setMSel] = useState<string | null>(null);
  const [payload, setData] = useState<Payload | null>(null);
  const [loading, setLoading] = useState(true);
  const [err, setErr] = useState<string | null>(null);
  const [on, setOn] = useState<Record<OKey, boolean>>({ vwap: true, ema9: false, ema20: false, orb: false, sr: false, em: false, alerts: false, pos: true, lower: true });
  const [hover, setHover] = useState<number | null>(null);
  const svgRef = useRef<SVGSVGElement | null>(null);
  const alertsApi = usePriceAlerts(symbol,!replayDate);
  const sess = useSession();
  const [candidate,setCandidate]=useState<number|null>(null);
  const [pending, setPending] = useState<number | null>(null);
  useEffect(()=>{setCandidate(null);setPending(null)},[symbol,range]);

  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const res = await fetch(`/api/market/bars?symbol=${encodeURIComponent(symbol)}&range=${range}${replayDate?"&date="+replayDate+"&timeframe=5m":""}`, { cache: "no-store", credentials: "same-origin" });
        const j = await res.json().catch(() => null);
        if (!live) return;
        if (!res.ok || !j) { setErr(j?.error ?? `Chart unavailable (${res.status})`); return; }
        if(j.symbol!==symbol||j.range!==range){setErr("Unexpected chart response");return}
        setData(j); setErr(null);
      } catch { if (live) setErr("Network error"); } finally { if (live) setLoading(false); }
    };
    setLoading(true); setMSel(null);setErr(null); setHover(null); void load();
    const t = setInterval(load, range === "1d" ? 60000 : 300000);
    return () => { live = false; clearInterval(t); };
  }, [symbol, range,replayDate]);

  const expected=replayDate?"5m":range==="1m"?"1d":range==="5d"?"15m":"5m";
  const data=payload?.symbol===symbol && payload.range===range && ((payload.requested_timeframe ?? payload.timeframe)===expected)?payload:null;
  const allBars = data?.symbol === symbol ? data.bars : [];
  const bars = useMemo(() => (replayDate && data?.timeframe !== "1d" ? allBars.filter((b) => etDate(b.ts) === replayDate) : allBars), [allBars, replayDate, data?.timeframe]);
  const ov: Row = replayDate?{}:data?.overlays ?? {};
  const pos = on.pos && !/option|spread|call|put|vertical/i.test(ov.position?.instrument_type??ov.position?.strategy_name??"") ? ov.position : null;
  const geo = useMemo(() => {
    if (!bars.length) return null;
    const lv: number[] = [];
    for (const b of bars) { lv.push(b.high, b.low); if (on.vwap && b.vwap) lv.push(b.vwap); }
    const extra: number[] = [];
    if (on.orb && ov.orb_high) extra.push(ov.orb_high, ov.orb_low ?? ov.orb_high);
    if (pos) for (const k of ["entry", "target", "stop"]) if (pos[k] != null) extra.push(Number(pos[k]));
    for (const m of tradeMarkers) if (Number.isFinite(m.price)) extra.push(m.price);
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
      bars.forEach((b, i) => { const v = pick(b); if (v==null || !(v>0)) { pen = false; return; } d += `${pen ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)}`; pen = true; });
      return d;
    };
    const ticks = Array.from({ length: 5 }, (_, i) => lo + ((hi - lo) * i) / 4);
    return { x, y, lo, hi, line, ticks, iw };
  }, [W,bars, on.vwap, on.orb, ov.orb_high, ov.orb_low, pos, tradeMarkers]);

  const daily = data?.timeframe === "1d";
  const marks = useMemo(() => {
    if (daily || !bars.length || !tradeMarkers.length) return [];
    const t0 = Date.parse(bars[0].ts), t1 = Date.parse(bars[bars.length - 1].ts) + 5 * 60000;
    const times = bars.map((b) => Date.parse(b.ts));
    return tradeMarkers.filter((m) => { const t = Date.parse(m.timestamp); return Number.isFinite(t) && t >= t0 && t <= t1 && Number.isFinite(m.price); }).map((m) => {
      const t = Date.parse(m.timestamp); let i = 0;
      for (let k = 0; k < times.length; k++) if (times[k] <= t) i = k;
      return { ...m, i };
    });
  }, [daily, bars, tradeMarkers]);
  const marksOn = showMarks && marks.length > 0;
  const selMark = marksOn ? marks.find((m) => m.id === mSel) ?? null : null;
  const first = bars[0], last = bars[bars.length - 1];
  useEffect(()=>{if(!replayDate&&range==="1d"&&last?.close>0)onLatest?.(last)},[last,onLatest,replayDate,range]);
  const hb = hover !== null ? bars[hover] : null;
  const shown = hb ?? last;
  const base = !replayDate && range === "1d" ? (data?.stats?.price != null && data?.stats?.day_change != null ? Number(data.stats.price) - Number(data.stats.day_change) : first?.open) : first?.open;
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

  const em = !replayDate && range === "1d" ? expectedMove ?? null : null;
  const maxVol = Math.max(1, ...bars.map((b) => b.volume));
  const st:Row = replayDate?{price:last?.close,day_change:delta,day_change_pct:deltaPct,day_high:bars.length?Math.max(...bars.map(b=>b.high)):null,day_low:bars.length?Math.min(...bars.map(b=>b.low)):null,vwap:last?.vwap,rsi14:last?.rsi14}:data?.stats ?? {};
  const hLine = (v: number | null | undefined, color: string, label: string, dash = "4 4") => {
    if (v==null || !(v>0) || !geo || v < geo.lo || v > geo.hi) return null;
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
    setCandidate(Math.round((geo.lo + (1 - (py - PAD.t) / ih) * (geo.hi - geo.lo)) * 100) / 100);
  };
  const activeAlerts = replayDate?[]:alertsApi.alerts.filter((a) => a.active && !a.triggered_at);
  const curPx = last?.close ?? (st.price != null ? Number(st.price) : null);
  const alertLine = (v: number, key: string, label: string, opacity = 1) => {
    if (!geo || v < geo.lo || v > geo.hi) return null;
    const yy = geo.y(v);
    return (<g key={key} opacity={opacity} pointerEvents="none"><line x1={PAD.l} x2={W - PAD.r} y1={yy} y2={yy} stroke="#fbbf24" strokeDasharray="5 4" strokeWidth={1.3} />
      <rect x={W - PAD.r + 1} y={yy - 7} width={PAD.r - 2} height={14} rx={3} fill="#fbbf24" />
      <text x={W - PAD.r + 4} y={yy + 3.5} fill="#09090b" fontSize={10} fontWeight={700}>{label}{n(v)}</text></g>);
  };

  return (
    <div ref={frame} className="mchart">
      <div className="mc-head">
        <div>
          <div className="mc-price"><FlashValue value={hb ? null : (shown?.close ?? null)} closed={!!replayDate || sess === "closed" || sess == null} text={n(shown?.close ?? st.price)} /></div>
          <div className={`mc-delta ${pnlCls(delta)}`}>{delta === null ? "—" : `${delta > 0 ? "+" : ""}${n(delta)} (${pct(deltaPct)})`}
            {data?.extendedHours?.extendedChangePct != null && !replayDate && <span className={`chgpill mc-ext ${pnlCls(data.extendedHours.extendedChangePct) || "flat"}`}>{data.currentSession === "overnight" ? "OVN" : data.currentSession === "pre" ? "PRE" : "AH"} {pct(data.extendedHours.extendedChangePct)}</span>}
            <span className="dim"> {hb ? tsFmt(hb.ts, daily) + (daily ? "" : " ET") : replayDate?replayDate:range === "1d" ? "Today" : range === "5d" ? "Past 5 days" : "Past month"}</span></div>
        </div>
        {priceLabels(st.price, last?.close).length > 1 && <span className="chip dim">{priceLabels(st.price, last?.close).map((p) => `${p.label} ${n(p.value)}`).join(" · ")}</span>}
        {em && <span className="chip em-chip" title={`1σ expected move to close · ${formatExpectedMove(em)}`}>{expectedMoveLabel(em)}</span>}
        {replayDate ? <span className="chip acc">Trade Replay · {replayDate} · 5m</span> : <div className="seg compact">{RANGES.map(([k, l]) => <button key={k} className={k === range ? "on" : ""} onClick={() => setRange(k)}>{l}</button>)}</div>}
      </div>
      <div className="pills" aria-label="Layers"><span className="dim small">Layers</span>{OVERLAYS.map(([k, l]) => {
        const disabled = k === "pos" && !ov.position;
        return <span key={k} style={{display:"inline-flex",alignItems:"center"}}><button className={`pill ${on[k] && !disabled ? "on" : ""}`} disabled={disabled} title={disabled ? "No open position on this symbol" : l}
          onClick={() => setOn((s) => ({ ...s, [k]: !s[k] }))}>
          {k === "vwap" || k === "ema9" || k === "ema20" ? <i style={{ background: COL[k] }} /> : null}{l}</button>{!["pos","sr"].includes(k)&&<InfoPopover topicId={k==="lower"?"rsi":k.startsWith("ema")?"ema":k}/>}</span>;
      })}
        {!daily && marks.length > 0 && <button className={`pill ${showMarks ? "on" : ""}`} aria-pressed={showMarks} onClick={() => { setShowMarks((v) => !v); setMSel(null); }}>
          <i style={{ background: MK.entry.color }} />Trade Markers<span className="cnt">{marks.length}</span></button>}</div>
      {err&&bars.length>0&&<div className="amber">Refresh delayed · last bar {last?tsFmt(last.ts,daily):"—"}</div>}
      {!err&&data?.fallback==="1mo-daily"&&range!=="1m"&&bars.length>0&&<div className="amber">Intraday bars unavailable · showing daily fallback ({data.timeframe})</div>}
      {!err&&data?.is_stale&&bars.length>0&&<div className="amber">Bars delayed · last bar {last?tsFmt(last.ts,daily):"—"}</div>}
      {err && !bars.length ? <div className="banner">{err}</div>
        : loading && !bars.length ? <div className="banner">Loading {symbol} chart…</div>
        : !bars.length || !geo ? <div className="banner">{data?.note ?? (replayDate ? `No matching 5m bars for ${symbol} on ${replayDate}.` : `No bars for ${symbol} yet.`)}</div> : (<>
        {!daily && <SessionLegend bars={bars} />}
        <svg ref={svgRef} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label={`${symbol} price chart`}
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)}
          onTouchStart={(e) => scrub(e.touches[0].clientX)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)} onClick={(e) => !replayDate&&pick(e.clientY)} style={{ cursor: "crosshair" }}>
          <defs><linearGradient id="mcfill" x1="0" x2="0" y1="0" y2="1"><stop offset="0%" stopColor={stroke} stopOpacity={0.22} /><stop offset="100%" stopColor={stroke} stopOpacity={0} /></linearGradient></defs>
          {!daily && sessionBands(bars).map((bd) => {
            const half = bars.length > 1 ? geo.iw / (bars.length - 1) / 2 : geo.iw / 2;
            const x0 = Math.max(PAD.l, geo.x(bd.from) - half), x1 = Math.min(W - PAD.r, geo.x(bd.to) + half), [lab, col, op] = SESS[bd.session];
            return <g key={`${bd.session}-${bd.from}`} pointerEvents="none">{op > 0 && <rect x={x0} y={PAD.t} width={Math.max(0, x1 - x0)} height={H - PAD.t - PAD.b} fill={col} opacity={op} />}
              {x1 - x0 > 26 && <text x={x0 + 4} y={PAD.t + 10} fill={col || "#9999a4"} fontSize={9} fontWeight={700} letterSpacing=".06em">{lab}</text>}</g>;
          })}
          {!daily && (() => { const fi = flatIndex(bars); if (fi < 0) return null; const fx = geo.x(fi);
            return <g pointerEvents="none"><line x1={fx} x2={fx} y1={PAD.t} y2={H - PAD.b} stroke="#fbbf24" strokeDasharray="3 3" strokeWidth={1} opacity={0.8} />
              <text x={fx - 3} y={H - PAD.b - 4} fill="#fbbf24" fontSize={9} textAnchor="end">3:20 FLAT</text></g>; })()}
          {geo.ticks.map((t) => <g key={t}><line x1={PAD.l} x2={W - PAD.r} y1={geo.y(t)} y2={geo.y(t)} stroke="var(--line)" />
            <text x={W - PAD.r + 4} y={geo.y(t) + 3} fill="#9999a4" fontSize={10}>{n(t)}</text></g>)}
          {on.orb && ov.orb_high != null && ov.orb_low != null && (
            <rect x={PAD.l} width={geo.iw} y={geo.y(Math.min(geo.hi, ov.orb_high))} height={Math.max(0, geo.y(Math.max(geo.lo, ov.orb_low)) - geo.y(Math.min(geo.hi, ov.orb_high)))} fill="#60a5fa" opacity={0.08} />)}
          {em && on.em && geo && (() => { const yu = geo.y(Math.min(em.upper, geo.hi)), yl = geo.y(Math.max(em.lower, geo.lo)); return <g pointerEvents="none"><rect x={PAD.l} width={W - PAD.l - PAD.r} y={yu} height={Math.max(0, yl - yu)} fill="#a78bfa" opacity={0.06} /></g>; })()}
          {em && on.em && hLine(em.upper, "#c4b5fd", "+1σ", "3 3")}
          {em && on.em && hLine(em.lower, "#c4b5fd", "-1σ", "3 3")}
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
          {on.alerts && activeAlerts.map((a) => alertLine(Number(a.target_price), a.id, "🔔"))}
          {pending != null && alertLine(pending, "pending", "+", 0.6)}
          {marksOn && marks.map((m) => {
            const c = MK[m.kind].color, cx = geo.x(m.i), cy = geo.y(m.price), act = m.id === mSel;
            const exitCol = m.kind === "exit" && m.pnl != null && m.pnl < 0 ? COL.down : c;
            return (<g key={m.id} style={{ cursor: "pointer" }} onClick={(e) => { e.stopPropagation(); setMSel(act ? null : m.id); }}
              role="button" tabIndex={0} onKeyDown={e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();setMSel(act?null:m.id)}}} aria-label={`${MK[m.kind].label} ${n(m.price)}`}>
              <line x1={cx} x2={cx} y1={cy} y2={m.kind === "entry" ? cy + 14 : cy - 14} stroke={exitCol} strokeWidth={1} opacity={0.6} />
              {m.kind === "entry" ? <path d={`M${cx},${cy + 4}l-6,10h12z`} fill={c} stroke="#000" strokeWidth={1} />
                : m.kind === "trim" ? <path d={`M${cx},${cy - 7}l6,7l-6,7l-6,-7z`} fill={c} stroke="#000" strokeWidth={1} />
                : <path d={`M${cx},${cy - 4}l-6,-10h12z`} fill={exitCol} stroke="#000" strokeWidth={1} />}
              <circle cx={cx} cy={cy} r={act ? 4 : 2.5} fill="#09090b" stroke={exitCol} strokeWidth={1.5} />
              <text x={cx} y={m.kind === "entry" ? cy + 25 : cy - 17} fill={exitCol} fontSize={11} fontWeight={700} textAnchor="middle">{m.kind === "entry" ? "IN" : m.kind === "trim" ? "TRIM" : "OUT"}</text>
            </g>);
          })}
          {hb && hover !== null && (<g>
            <line x1={geo.x(hover)} x2={geo.x(hover)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" strokeWidth={1} />
            <circle cx={geo.x(hover)} cy={geo.y(hb.close)} r={4} fill={stroke} stroke="#000" strokeWidth={1.5} /></g>)}
          <text x={PAD.l} y={H - 4} fill="#9999a4" fontSize={10}>{tsFmt(first.ts, daily)}</text>
          <text x={W - PAD.r} y={H - 4} fill="#9999a4" fontSize={10} textAnchor="end">{tsFmt(last.ts, daily)}</text>
        </svg>
        {selMark && (<div className="mc-tip" role="status" style={{ borderColor: MK[selMark.kind].color }}>
          <span style={{ color: MK[selMark.kind].color }}><b>{MK[selMark.kind].label}</b></span>
          <span>{tsFmt(selMark.timestamp, false)} ET</span><span>Price <b>{n(selMark.price)}</b></span>
          {selMark.pnl != null && <span>P&amp;L <b className={pnlCls(selMark.pnl)}>{selMark.pnl >= 0 ? "+" : "-"}${Math.abs(selMark.pnl).toFixed(2)}</b></span>}
          {selMark.label && <span className="dim">{formatLabel(selMark.label)}</span>}
          <button className="pill" onClick={() => setMSel(null)} aria-label="Close marker details">✕</button></div>)}
        {hb && (<div className="mc-tip">
          <span>O <b>{n(hb.open)}</b></span><span>H <b>{n(hb.high)}</b></span><span>L <b>{n(hb.low)}</b></span><span>C <b>{n(hb.close)}</b></span>
          <span>Vol <b>{vol(hb.volume)}</b></span>
          {on.vwap && <span style={{ color: COL.vwap }}>VWAP <b>{metric(hb.vwap)}</b></span>}
          {on.ema9 && <span style={{ color: COL.ema9 }}>EMA9 <b>{n(hb.ema9)}</b></span>}
          {on.ema20 && <span style={{ color: COL.ema20 }}>EMA20 <b>{n(hb.ema20)}</b></span>}
          <span>RSI <b>{metric(hb.rsi14, 1)}</b></span></div>)}
        {on.lower && (<svg viewBox={`0 0 ${W} ${LH}`} className="mc-svg lower" aria-label="Volume and RSI"
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)}>
          {bars.map((b, i) => {
            const bw = Math.max(1, geo.iw / bars.length - 1), h = (b.volume / maxVol) * (LH - 20);
            return <rect key={b.ts} x={Math.max(PAD.l,geo.x(i) - bw / 2)} y={LH - 4 - h} width={Math.min(bw,W-PAD.r-Math.max(PAD.l,geo.x(i)-bw/2))} height={h} fill={b.close >= b.open ? COL.up : COL.down} opacity={hover === i ? 0.9 : 0.35} />;
          })}
          {[70, 30].map((lvl) => <g key={lvl}><line x1={PAD.l} x2={W - PAD.r} y1={4 + (1 - lvl / 100) * (LH - 8)} y2={4 + (1 - lvl / 100) * (LH - 8)} stroke="#9999a4" strokeDasharray="3 3" />
            <text x={W - PAD.r + 4} y={4 + (1 - lvl / 100) * (LH - 8) + 3} fill="#9999a4" fontSize={9}>{lvl}</text></g>)}
          <path d={(() => { let d = "", pen = false; bars.forEach((b, i) => { if (b.rsi14 == null) { pen = false; return; } d += `${pen ? "L" : "M"}${geo.x(i).toFixed(1)},${(4 + (1 - b.rsi14 / 100) * (LH - 8)).toFixed(1)}`; pen = true; }); return d; })()}
            fill="none" stroke="#e879f9" strokeWidth={1.2} />
          <text x={PAD.l + 2} y={11} fill="#aaaab4" fontSize={9}>VOL · RSI (14)</text>
          {hover !== null && <line x1={geo.x(hover)} x2={geo.x(hover)} y1={0} y2={LH} stroke="#8a8a94" />}
        </svg>)}
      </>)}
      {!replayDate&&candidate!=null&&<div className="row"><button onClick={()=>{setPending(candidate);setCandidate(null)}}>Add alert at {n(candidate)}</button><button onClick={()=>setCandidate(null)}>Cancel</button></div>}
      {!replayDate&&<PriceAlertsPanel key={symbol} symbol={symbol} current={curPx} api={alertsApi} pending={pending} onClearPending={() => setPending(null)}
        levels={[{ key: "vwap", label: "VWAP", price: st.vwap ?? last?.vwap }, { key: "orbh", label: "ORB High", price: ov.orb_high }, { key: "orbl", label: "ORB Low", price: ov.orb_low },
          { key: "sup", label: "Support", price: Array.isArray(ov.support) ? ov.support[0] : null }, { key: "res", label: "Resistance", price: Array.isArray(ov.resistance) ? ov.resistance[0] : null }]} />}
      <div className="statstrip">
        <div><small>Day change</small><b className={pnlCls(st.day_change)}>{st.day_change == null ? "—" : `${Number(st.day_change) > 0 ? "+" : ""}${n(st.day_change)}`} <span>{pct(st.day_change_pct)}</span></b></div>
        <div><small>Day high</small><b>{n(st.day_high)}</b></div>
        <div><small>Day low</small><b>{n(st.day_low)}</b></div>
        <div><small>RVOL <InfoPopover topicId="rvol"/></small><b>{metric(st.rvol,1,"x")}</b></div>
        <div><small>ATR <InfoPopover topicId="atr"/></small><b>{metric(st.atr)}</b></div>
        <div><small>VWAP <InfoPopover topicId="vwap"/></small><b>{metric(st.vwap)}</b></div>
        <div><small>RSI 14 <InfoPopover topicId="rsi"/></small><b className={st.rsi14 == null ? "" : Number(st.rsi14) >= 70 ? "down" : Number(st.rsi14) <= 30 ? "up" : ""}>{metric(st.rsi14, 1)}</b></div>
      </div>
      {data && <div className="dim small mc-src">{data.timeframe} bars · {data.source === "yahoo" ? "Yahoo Finance (cached to Neon)" : data.source === "neon" ? "Neon" : "unavailable"}</div>}
    </div>
  );
}
