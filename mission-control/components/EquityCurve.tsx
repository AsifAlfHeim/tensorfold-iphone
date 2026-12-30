"use client";
import { equityDomain, milestoneStrip } from "@/lib/round10";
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
  const [view, setView] = useState<"raw" | "trading">("raw");
  const [logOpen, setLogOpen] = useState(false);
  const [tick, setTick] = useState(0);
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
    setHover(null); setErr(null); void load();
    const t = setInterval(() => { if (!document.hidden) void load(); }, 30000);
    return () => { live = false; clearInterval(t); };
  }, [range, tick]);

  const matched = data?.range === range ? data : null;
  const pts: Row[] = matched?.points ?? [];
  const milestones: Row[] = matched?.milestones ?? [];
  const geo = useMemo(() => {
    if (!pts.length) return null;
    const tr = view === "trading";
    const val = (p: Row) => Number(tr ? p.trading_return_pct ?? 0 : p.total_equity);
    const vals = pts.map(val);
    // Auto-scale to observed equity only; milestones render as an off-scale strip instead of flattening the line.
    const [lo, hi] = equityDomain(vals) ?? [0, 1];
    const iw = W - PAD.l - PAD.r, ih = H - PAD.t - PAD.b;
    const dates=pts.map(p=>Date.parse(p.recorded_at));
    const span=dates[dates.length-1]-dates[0];
    const x=(i:number)=>PAD.l+(pts.length===1?iw/2:iw*(span>0?(dates[i]-dates[0])/span:i/(pts.length-1)));
    const y = (v: number) => PAD.t + (1 - (v - lo) / (hi - lo)) * ih;
    const d = pts.length === 1 ? `M${PAD.l},${y(vals[0])}L${W - PAD.r},${y(vals[0])}` : pts.map((p, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(val(p)).toFixed(1)}`).join("");
    const at = (iso: string) => { const t = Date.parse(iso), t0 = dates[0], t1 = dates[dates.length - 1]; if (!(t >= t0 && t <= t1) || pts.length < 2) return null; return PAD.l + iw * (span > 0 ? (t - t0) / span : 0.5); };
    Object.assign(y, { lo, hi });
    return { x, y: y as typeof y & { lo: number; hi: number }, d, iw, val, at };
  }, [pts, milestones, miles, view]);
  const flows: Row[] = matched?.cashflows ?? [];
  const cs: Row | null = matched?.cashflows_available === false ? null : (matched?.cashflow_summary ?? null);

  const hp = hover !== null ? pts[hover] : null;
  const start = matched?.start_equity ?? null;
  const cur = hp ? Number(hp.total_equity) : matched?.end_equity ?? null;
  const trPct = matched?.cashflows_available === false ? null : (hp ? hp.trading_return_pct : matched?.cashflow_summary?.trading_return_pct);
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
          <small className="dim">Account equity {matched?.account_mask ? `· ${matched.account_mask}` : ""}</small>
          <div className="mc-price">{usd(cur)}</div>
          <div className={`mc-delta ${pnlCls(view === "trading" ? trPct : ret)}`}>{view === "trading" ? <>{trPct == null ? "—" : pct(trPct)} trading return</> : ret === null ? "—" : `${ret >= 0 ? "+" : ""}${usd(ret)} (${pct(retPct)})`}
            <span className="dim"> {hp ? fmt(hp.recorded_at) + " ET" : RANGES.find(([k]) => k === range)?.[1]}</span></div>
        </div>
        <div className="seg compact">{RANGES.map(([k, l]) => <button key={k} className={k === range ? "on" : ""} onClick={() => setRange(k)}>{l}</button>)}</div>
      </div>
      <div className="row small"><div className="seg compact">{([["raw", "Raw Equity"], ["trading", "Trading Return %"]] as const).map(([k, l]) => <button key={k} type="button" className={view === k ? "on" : ""} onClick={() => setView(k)}>{l}</button>)}</div>
        <button type="button" className="hdr-btn" onClick={() => setLogOpen(true)}>Log Deposit / Withdrawal</button></div>
      {cs && <div className="statstrip sub"><div><small>Trading P&amp;L</small><b className={pnlCls(cs.trading_pnl_usd)}>{usd(cs.trading_pnl_usd)}</b></div>
        <div><small>Trading return</small><b className={pnlCls(cs.trading_return_pct)}>{pct(cs.trading_return_pct)}</b></div>
        <div><small>Net deposits</small><b>{usd(cs.net_cashflow_usd)}</b></div><div><small>Raw change</small><b className={pnlCls(cs.raw_change_usd)}>{usd(cs.raw_change_usd)}</b></div></div>}
      <CashflowDrawer open={logOpen} onClose={() => setLogOpen(false)} flows={flows} onChange={() => setTick((t) => t + 1)} />
      <div className="pills">{milestones.map((m) => (
        <button key={m.value} className={`pill ${miles[m.value] ? "on" : ""}`} onClick={() => setMiles((s) => ({ ...s, [m.value]: !s[m.value] }))} title={m.risk_label}>{m.label}</button>))}</div>
      {matched?.cashflows_available === false && <div className="amber">Cashflow ledger unavailable · trading return hidden (raw equity only)</div>}
      {matched?.stale_fallback && <div className="amber">No samples in selected window · showing last recorded balance ({fmt(pts[0]?.recorded_at)} ET)</div>}
      {err && <div className="amber" role="alert">{err}</div>}
      {(()=>{const ms=milestoneStrip(matched?.end_equity==null?null:Number(matched.end_equity),milestones.map((m)=>Number(m.value)));return ms.next?<div className="chip dim" data-testid="milestone-strip">Next milestone {usd(ms.next).replace(".00","")} · {ms.pct?.toFixed(0)}% there (off-scale)</div>:null})()}
      {err && !pts.length ? <div className="banner">{err}</div> : !pts.length || !geo ? <div className="banner">{data && !matched ? `Loading ${RANGES.find(([k]) => k === range)?.[1]} history…` : "No equity history yet. It appears after the first Brokerage Manager sync."}</div> : (
        <svg ref={ref} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label="Equity curve"
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)}
          onTouchStart={(e) => scrub(e.touches[0].clientX)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)}>
          <defs><linearGradient id="eqfill" x1="0" x2="0" y1="0" y2="1"><stop offset="0%" stopColor={color} stopOpacity={0.2} /><stop offset="100%" stopColor={color} stopOpacity={0} /></linearGradient></defs>
          {milestones.filter((m) => miles[m.value] && view === "raw" && m.value >= geo.y.lo && m.value <= geo.y.hi).map((m) => (<g key={m.value}>
            <line x1={PAD.l} x2={W - PAD.r} y1={geo.y(m.value)} y2={geo.y(m.value)} stroke="#fbbf24" strokeDasharray="5 4" opacity={0.8} />
            <text x={W - PAD.r + 4} y={geo.y(m.value) + 3} fill="#fbbf24" fontSize={10}>{usd(m.value).replace(".00", "")}</text></g>))}
          {flows.map((c) => { const xx = geo.at(c.occurred_at); if (xx == null) return null; const w = c.flow_type === "withdrawal";
            return <g key={`cf${c.id}`}><line x1={xx} x2={xx} y1={PAD.t} y2={H - PAD.b} stroke={w ? "#f87171" : "#60a5fa"} strokeDasharray="2 3" opacity={0.7} />
              <text x={xx + 3} y={PAD.t + 9} fontSize={10} fill={w ? "#f87171" : "#60a5fa"}>{w ? "−" : "+"}{usd(c.amount).replace(".00", "")}</text><title>{`${w ? "Withdrawal" : "Deposit"} ${usd(c.amount)}${c.note ? " · " + c.note : ""}`}</title></g>; })}
          {start !== null && view === "raw" && <line x1={PAD.l} x2={W - PAD.r} y1={geo.y(Number(start))} y2={geo.y(Number(start))} stroke="#3a3a42" strokeDasharray="1 3" />}
          <path d={`${geo.d}L${pts.length === 1 ? W - PAD.r : geo.x(pts.length - 1)},${H - PAD.b}L${PAD.l},${H - PAD.b}Z`} fill="url(#eqfill)" />
          <path d={geo.d} fill="none" stroke={color} strokeWidth={2} strokeLinejoin="round" />
          {hp && hover !== null && (<g><line x1={geo.x(hover)} x2={geo.x(hover)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" />
            <circle cx={geo.x(hover)} cy={geo.y(geo.val(hp))} r={4} fill={color} stroke="#000" strokeWidth={1.5} /></g>)}
          {pts.length>1&&[...new Set([0,Math.floor(pts.length/2),pts.length-1])].map(i=><text key={i} x={geo.x(i)} y={H-2} textAnchor={i===0?"start":i===pts.length-1?"end":"middle"} fontSize={11} fill="#aaaab4">{fmt(pts[i].recorded_at)}</text>)}
        </svg>)}
      {hp && <div className="mc-tip"><span>Cash <b>{usd(hp.cash)}</b></span><span>Buying power <b>{usd(hp.buying_power)}</b></span>
        <span>Day P&amp;L <b className={pnlCls(hp.day_pnl)}>{usd(hp.day_pnl)}</b></span></div>}
      {pts.length === 1 && <div className="dim small">Single live point. The curve builds with each sync (no back-filled gains).</div>}
    </div>
  );
}

/** Inline drawer for logging and deleting deposits / withdrawals. */
function CashflowDrawer({ open, onClose, flows, onChange }: { open: boolean; onClose: () => void; flows: Row[]; onChange: () => void }) {
  const [amount, setAmount] = useState(""); const [type, setType] = useState<"deposit" | "withdrawal">("deposit");
  const [when, setWhen] = useState(""); const [note, setNote] = useState(""); const [err, setErr] = useState<string | null>(null); const [busy, setBusy] = useState(false);
  if (!open) return null;
  const call = async (init: RequestInit, url = "/api/portfolio/cashflows") => {
    setBusy(true); setErr(null);
    try { const r = await fetch(url, { ...init, headers: { "content-type": "application/json" }, credentials: "same-origin" }); const j = await r.json().catch(() => ({}));
      if (!r.ok) { setErr(j.error ?? `Request failed (${r.status})`); return false; } onChange(); return true; } catch { setErr("Network error"); return false; } finally { setBusy(false); }
  };
  const submit = async (e: React.FormEvent) => { e.preventDefault();
    if (await call({ method: "POST", body: JSON.stringify({ amount: Number(amount), flow_type: type, note, occurred_at: when ? new Date(when).toISOString() : undefined }) })) { setAmount(""); setNote(""); setWhen(""); } };
  return <div className="cf-drawer" role="dialog" aria-label="Log deposit or withdrawal">
    <div className="row"><b>Log Deposit / Withdrawal</b><button type="button" onClick={onClose} aria-label="Close">×</button></div>
    <form onSubmit={submit} className="cf-form">
      <div className="seg compact">{(["deposit", "withdrawal"] as const).map((k) => <button key={k} type="button" className={type === k ? "on" : ""} onClick={() => setType(k)}>{k === "deposit" ? "Deposit" : "Withdrawal"}</button>)}</div>
      <input inputMode="decimal" placeholder="Amount (USD)" value={amount} onChange={(e) => setAmount(e.target.value)} aria-label="Amount" required />
      <input type="datetime-local" value={when} onChange={(e) => setWhen(e.target.value)} aria-label="Date" />
      <input placeholder="Note (optional)" value={note} maxLength={280} onChange={(e) => setNote(e.target.value)} aria-label="Note" />
      <button type="submit" disabled={busy || !(Number(amount) > 0)}>{busy ? "Saving…" : "Save"}</button>
    </form>
    {err && <div className="down" role="alert">{err}</div>}
    {flows.length > 0 && <ul className="feed">{flows.map((c) => <li key={c.id} className="row small"><span>{c.flow_type === "withdrawal" ? "−" : "+"}{usd(c.amount)} · {fmt(c.occurred_at)}{c.note ? ` · ${c.note}` : ""}</span>
      <button type="button" disabled={busy} aria-label="Delete cash flow" onClick={() => void call({ method: "DELETE" }, `/api/portfolio/cashflows?id=${c.id}`)}>Delete</button></li>)}</ul>}
  </div>;
}
