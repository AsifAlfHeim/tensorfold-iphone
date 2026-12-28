"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { pct, pnlCls, usd, type Row } from "./format";

const RANGES = [["1d", "1D"], ["1w", "1W"], ["1m", "1M"], ["all", "ALL"]] as const;
const W = 720, H = 200, PAD = { l: 8, r: 70, t: 12, b: 16 };
const fmt = (iso: string | null) => (iso ? new Date(iso).toLocaleString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) : "—");

/** Robinhood-style account equity curve from /api/portfolio/history. */
export function EquityCurve() {
  const [range, setRange] = useState<string>("all");
  const [data, setData] = useState<Row | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [miles, setMiles] = useState<Record<number, boolean>>({ 1000: false, 5000: false });
  const [hover, setHover] = useState<number | null>(null);
  const ref = useRef<SVGSVGElement | null>(null);
  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const res = await fetch(`/api/portfolio/history?range=${range}`, { cache: "no-store", credentials: "same-origin" });
        const j = await res.json().catch(() => null);
        if (!live) return;
        if (!res.ok || !j) { setErr(j?.error ?? `History unavailable (${res.status})`); return; }
        setData(j); setErr(null);
      } catch { if (live) setErr("Network error"); }
    };
    setHover(null); void load();
    const t = setInterval(load, 30000);
    return () => { live = false; clearInterval(t); };
  }, [range]);

  const pts: Row[] = data?.points ?? [];
  const milestones: Row[] = data?.milestones ?? [];
  const geo = useMemo(() => {
    if (!pts.length) return null;
    const vals = pts.map((p) => Number(p.total_equity));
    for (const m of milestones) if (miles[m.value]) vals.push(Number(m.value));
    let lo = Math.min(...vals), hi = Math.max(...vals);
    const pad = (hi - lo) * 0.08 || Math.max(1, hi * 0.02); lo -= pad; hi += pad;
    const iw = W - PAD.l - PAD.r, ih = H - PAD.t - PAD.b;
    const dates=pts.map(p=>Date.parse(p.recorded_at));
    const span=dates[dates.length-1]-dates[0];
    const x=(i:number)=>PAD.l+(pts.length===1?iw/2:iw*(span>0?(dates[i]-dates[0])/span:i/(pts.length-1)));
    const y = (v: number) => PAD.t + (1 - (v - lo) / (hi - lo)) * ih;
    const d = pts.length === 1 ? `M${PAD.l},${y(vals[0])}L${W - PAD.r},${y(vals[0])}` : pts.map((p, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(Number(p.total_equity)).toFixed(1)}`).join("");
    return { x, y, d, iw };
  }, [pts, milestones, miles]);

  const hp = hover !== null ? pts[hover] : null;
  const start = data?.start_equity ?? null;
  const cur = hp ? Number(hp.total_equity) : data?.end_equity ?? null;
  const ret = cur !== null && start !== null ? cur - Number(start) : null;
  const retPct = ret !== null && start ? (ret / Number(start)) * 100 : null;
  const color = (ret ?? 0) >= 0 ? "#34d399" : "#f87171";
  const scrub = (cx: number) => {
    const el = ref.current; if (!el || !geo || pts.length < 2) return;
    const r = el.getBoundingClientRect();
    const px=(cx-r.left)/r.width*W;
    setHover(pts.reduce((best,_,i)=>Math.abs(geo.x(i)-px)<Math.abs(geo.x(best)-px)?i:best,0));
  };

  return (
    <div className="equity">
      <div className="mc-head">
        <div>
          <small className="dim">Account equity {data?.account_mask ? `· ${data.account_mask}` : ""}</small>
          <div className="mc-price">{usd(cur)}</div>
          <div className={`mc-delta ${pnlCls(ret)}`}>{ret === null ? "—" : `${ret >= 0 ? "+" : ""}${usd(ret)} (${pct(retPct)})`}
            <span className="dim"> {hp ? fmt(hp.recorded_at) + " ET" : RANGES.find(([k]) => k === range)?.[1]}</span></div>
        </div>
        <div className="seg compact">{RANGES.map(([k, l]) => <button key={k} className={k === range ? "on" : ""} onClick={() => setRange(k)}>{l}</button>)}</div>
      </div>
      <div className="pills">{milestones.map((m) => (
        <button key={m.value} className={`pill ${miles[m.value] ? "on" : ""}`} onClick={() => setMiles((s) => ({ ...s, [m.value]: !s[m.value] }))} title={m.risk_label}>{m.label}</button>))}</div>
      {err && !pts.length ? <div className="banner">{err}</div> : !pts.length || !geo ? <div className="banner">No equity history yet. It appears after the first Brokerage Manager sync.</div> : (
        <svg ref={ref} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label="Equity curve"
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)}
          onTouchStart={(e) => scrub(e.touches[0].clientX)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)}>
          <defs><linearGradient id="eqfill" x1="0" x2="0" y1="0" y2="1"><stop offset="0%" stopColor={color} stopOpacity={0.2} /><stop offset="100%" stopColor={color} stopOpacity={0} /></linearGradient></defs>
          {milestones.filter((m) => miles[m.value]).map((m) => (<g key={m.value}>
            <line x1={PAD.l} x2={W - PAD.r} y1={geo.y(m.value)} y2={geo.y(m.value)} stroke="#fbbf24" strokeDasharray="5 4" opacity={0.8} />
            <text x={W - PAD.r + 4} y={geo.y(m.value) + 3} fill="#fbbf24" fontSize={10}>{usd(m.value).replace(".00", "")}</text></g>))}
          {start !== null && <line x1={PAD.l} x2={W - PAD.r} y1={geo.y(Number(start))} y2={geo.y(Number(start))} stroke="#3a3a42" strokeDasharray="1 3" />}
          <path d={`${geo.d}L${pts.length === 1 ? W - PAD.r : geo.x(pts.length - 1)},${H - PAD.b}L${PAD.l},${H - PAD.b}Z`} fill="url(#eqfill)" />
          <path d={geo.d} fill="none" stroke={color} strokeWidth={2} strokeLinejoin="round" />
          {hp && hover !== null && (<g><line x1={geo.x(hover)} x2={geo.x(hover)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" />
            <circle cx={geo.x(hover)} cy={geo.y(Number(hp.total_equity))} r={4} fill={color} stroke="#000" strokeWidth={1.5} /></g>)}
          {pts.length>1&&[...new Set([0,Math.floor(pts.length/2),pts.length-1])].map(i=><text key={i} x={geo.x(i)} y={H-2} textAnchor={i===0?"start":i===pts.length-1?"end":"middle"} fontSize={11} fill="#aaaab4">{fmt(pts[i].recorded_at)}</text>)}
        </svg>)}
      {hp && <div className="mc-tip"><span>Cash <b>{usd(hp.cash)}</b></span><span>Buying power <b>{usd(hp.buying_power)}</b></span>
        <span>Day P&amp;L <b className={pnlCls(hp.day_pnl)}>{usd(hp.day_pnl)}</b></span></div>}
      {pts.length === 1 && <div className="dim small">Single live point. The curve builds with each sync (no back-filled gains).</div>}
    </div>
  );
}
