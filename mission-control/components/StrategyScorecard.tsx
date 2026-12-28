"use client";
import { formatLabel } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { strategyTopic } from "./playbookData";
import { useEffect, useMemo, useRef, useState } from "react";
import { n, pct, pnlCls, usd, type Row } from "./format";

const W = 720, H = 200, PAD = { l: 8, r: 64, t: 12, b: 16 };
const SERIES = [["live", "Live Playbook", "#34d399"], ["shadowSpy", "Shadow SPY", "#60a5fa"], ["shadowQqq", "Shadow QQQ", "#c4b5fd"]] as const;
type Key = (typeof SERIES)[number][0];

/** Live Playbook vs Parked Shadow (SPY & QQQ) comparison + per-strategy scorecard from /api/strategies/scorecard. */
export function StrategyScorecard({ initial = null }: { initial?: Row | null }) {
  const [data, setData] = useState<Row | null>(initial);
  const [err, setErr] = useState<string | null>(null);
  const [mode, setMode] = useState<"pct" | "usd">("pct");
  const [on, setOn] = useState<Record<Key, boolean>>({ live: true, shadowSpy: true, shadowQqq: true });
  const [hover, setHover] = useState<number | null>(null);
  const ref = useRef<SVGSVGElement | null>(null);
  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const res = await fetch("/api/strategies/scorecard", { cache: "no-store", credentials: "same-origin" });
        const j = await res.json().catch(() => null);
        if (!live) return;
        if (!res.ok || !j) { setErr(j?.error ?? `Scorecard unavailable (${res.status})`); return; }
        setData(j); setErr(null);
      } catch { if (live) setErr("Network error"); }
    };
    void load();
    const t = setInterval(load, 30000);
    return () => { live = false; clearInterval(t); };
  }, []);

  const pts: Row[] = data?.comparison?.aligned ?? [];
  const val = (p: Row, k: Key) => { const v = p[k]; return v ? Number(mode === "pct" ? v.normalizedPct : v.equity) : null; };
  const geo = useMemo(() => {
    const vs = pts.flatMap((p) => SERIES.filter(([k]) => on[k]).map(([k]) => val(p, k))).filter((v): v is number => v !== null);
    if (!pts.length || !vs.length) return null;
    let lo = Math.min(...vs), hi = Math.max(...vs); const pad = (hi - lo) * 0.1 || 1; lo -= pad; hi += pad;
    const iw = W - PAD.l - PAD.r;
    const x = (i: number) => PAD.l + (pts.length === 1 ? iw / 2 : (i / (pts.length - 1)) * iw);
    const y = (v: number) => PAD.t + (1 - (v - lo) / (hi - lo)) * (H - PAD.t - PAD.b);
    const path = (k: Key) => { let d = "", pen = false; pts.forEach((p, i) => { const v = val(p, k); if (v === null) { pen = false; return; } d += `${pen ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)}`; pen = true; }); return d; };
    return { x, y, iw, lo, hi, paths: Object.fromEntries(SERIES.map(([k]) => [k, path(k)])) as Record<Key, string> };
  }, [pts, on, mode]); // eslint-disable-line react-hooks/exhaustive-deps
  const scrub = (cx: number) => {
    const el = ref.current; if (!el || !geo || pts.length < 2) return;
    const r = el.getBoundingClientRect();
    setHover(Math.max(0, Math.min(pts.length - 1, Math.round(((((cx - r.left) / r.width) * W - PAD.l) / geo.iw) * (pts.length - 1)))));
  };
  const hp = hover !== null ? pts[hover] : null;
  const fmt = (v: number | null) => (v === null ? "—" : mode === "pct" ? pct(v) : usd(v));
  const rows: Row[] = data?.rows ?? [];
  const maxW = Math.max(1, ...rows.map((r) => Number(r.weightPct ?? 0)));

  return (
    <section className="card" id="scorecard"><h2>Strategy Scorecard · Live vs Parked Shadow</h2>
      <div className="row" style={{ flexWrap: "wrap" }}>
        <div className="pills">{SERIES.map(([k, l, c]) => <button key={k} className={`pill ${on[k] ? "on" : ""}`} onClick={() => setOn((s) => ({ ...s, [k]: !s[k] }))}><i style={{ background: c }} />{l}</button>)}</div>
        <div className="seg compact"><button className={mode === "pct" ? "on" : ""} onClick={() => setMode("pct")}>%</button><button className={mode === "usd" ? "on" : ""} onClick={() => setMode("usd")}>$</button></div>
      </div>
      {err && !data ? <div className="banner">{err}</div> : !Object.values(on).some(Boolean)?<div className="banner">All series hidden. Choose a series to show it.</div>: !geo ? <div className="banner">No comparison history yet. Curves build from real syncs and closed shadow trades only.</div> : (
        <svg ref={ref} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label="Live vs shadow comparison"
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)}
          onTouchStart={(e) => scrub(e.touches[0].clientX)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)}>
          {mode === "pct" && geo.lo < 0 && geo.hi > 0 && <line x1={PAD.l} x2={W - PAD.r} y1={geo.y(0)} y2={geo.y(0)} stroke="#3a3a42" strokeDasharray="1 3" />}
          {[geo.lo, geo.hi].map((v, i) => <text key={i} x={W - PAD.r + 4} y={geo.y(v) + (i ? 10 : -2)} fill="#8a8a94" fontSize={10}>{fmt(v)}</text>)}
          {SERIES.filter(([k]) => on[k]).map(([k, , c]) => <path key={k} d={geo.paths[k]} fill="none" stroke={c} strokeWidth={2} strokeLinejoin="round" />)}
          {hover !== null && <line x1={geo.x(hover)} x2={geo.x(hover)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" />}
          {hp && hover !== null && SERIES.filter(([k]) => on[k] && val(hp, k) !== null).map(([k, , c]) => <circle key={k} cx={geo.x(hover)} cy={geo.y(val(hp, k) as number)} r={3.5} fill={c} stroke="#000" />)}
        </svg>)}
      {hp && <div className="mc-tip"><span>{new Date(hp.t).toLocaleString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" })} ET</span>
        {SERIES.map(([k, l]) => <span key={k}>{l} <b className={pnlCls(hp[k]?.normalizedPct)}>{fmt(val(hp, k))}</b></span>)}</div>}
      <div className="statstrip">
        <div><small>Live trades</small><b>{data?.totals?.live?.tradeCount ?? 0}</b></div>
        <div><small>Live P&amp;L</small><b className={pnlCls(data?.totals?.live?.totalPnl)}>{usd(data?.totals?.live?.totalPnl ?? 0)}</b></div>
        <div><small>Shadow trades</small><b>{data?.totals?.shadow?.tradeCount ?? 0}</b></div>
        <div><small>Shadow P&amp;L</small><b className={pnlCls(data?.totals?.shadow?.totalPnl)}>{usd(data?.totals?.shadow?.totalPnl ?? 0)}</b></div>
      </div>
      <table><thead><tr><th>Strategy</th><th>Rating</th><th>Weight</th><th>Trades</th><th>Win%</th><th>PF</th><th>Avg W / L</th><th>Total P&amp;L</th></tr></thead><tbody>
        {rows.map((r) => (<tr key={r.strategyId}>
          <td>{formatLabel(r.name)}<InfoPopover topicId={strategyTopic(r.strategyId+' '+r.name)}/><small className="dim" style={{ display: "block" }}>{formatLabel(r.category)} · {formatLabel(r.status)}</small></td>
          <td><span className="stars" aria-label={`${r.rating ?? 0} of 5`}>{[1, 2, 3, 4, 5].map((i) => <i key={i} className={i <= Number(r.rating ?? 0) ? "on" : ""} />)}</span></td>
          <td><div className="wbar"><span style={{ width: `${(Number(r.weightPct ?? 0) / maxW) * 100}%` }} /></div><small>{r.weightPct === null ? "—" : `${n(r.weightPct, 0)}%`}</small></td>
          <td>{r.tradeCount}{r.tradeCount ? <small className="dim"> ({r.wins}W/{r.losses}L)</small> : null}</td>
          <td>{r.winRate === null ? "—" : `${n(r.winRate, 0)}%`}</td><td>{r.profitFactor === null ? "—" : n(r.profitFactor)}</td>
          <td><span className="up">{r.avgWin === null ? "—" : usd(r.avgWin)}</span> / <span className="down">{r.avgLoss === null ? "—" : usd(r.avgLoss)}</span></td>
          <td className={r.tradeCount ? pnlCls(r.totalPnl) : ""}>{usd(r.totalPnl)}</td></tr>))}
        {!rows.length && <tr><td className="dim" colSpan={8}>No live playbook strategies synced yet</td></tr>}</tbody></table>
    </section>
  );
}
