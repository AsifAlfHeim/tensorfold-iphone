"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { activeOptionStrategies, underlyingOf } from "@/lib/options";
import { analyzeStrategy, defaultIv, flatCloseoutCountdown, legsFromPosition, timeDecayHeatmap, whatIfPresets, type PayoffLeg, type WhatIfPreset } from "@/lib/optionsPayoff";
import { HouseMoneyTracker } from "./HouseMoneyTracker";
import { GreeksMeter } from "./GreeksMeter";
import { PREVIEW_EVENT, type PayoffPreviewDetail } from "./OptionsChainSandbox";
import { n, pct, pnlCls, usd, type Row } from "./format";

const W = 720, H = 240, PAD = { l: 56, r: 12, t: 12, b: 22 };
type Model = { key: string; title: string; underlying: string; legs: PayoffLeg[]; dte: number; iv: number | null; net: number | null; netType: string | null; preview: boolean };

const legIv = (legs: PayoffLeg[]) => legs.find((l) => l.iv)?.iv ?? null;

/** OptionStrat / thinkorswim-style payoff visualizer with T+0 curve, heatmap and What-If preview mode. */
export function OptionsPayoffVisualizer({ initialPositions = [], initialOpenPositions = [], initialMarket = [], symbol }: { initialPositions?: Row[]; initialOpenPositions?: Row[]; initialMarket?: Row[]; symbol?: string }) {
  const [positions, setPositions] = useState(initialPositions);
  const [openPositions, setOpenPositions] = useState(initialOpenPositions);
  const [market, setMarket] = useState(initialMarket);
  const [now, setNow] = useState<Date | null>(null);
  const [sel, setSel] = useState(0);
  const [mode, setMode] = useState<"usd" | "pct">("usd");
  const [hover, setHover] = useState<number | null>(null);
  const [presetId, setPresetId] = useState("spy-bull-put");
  const [edit, setEdit] = useState<{ legs: PayoffLeg[]; dte: number; iv: number; qty: number } | null>(null);
  const ref = useRef<SVGSVGElement | null>(null);
  const [ext, setExt] = useState<PayoffPreviewDetail | null>(null);
  useEffect(() => {
    const h = (e: Event) => { const d = (e as CustomEvent<PayoffPreviewDetail>).detail; if (d && d.legs?.length && (!symbol || d.underlying === symbol)) { setExt(d); setHover(null); } };
    window.addEventListener(PREVIEW_EVENT, h);
    return () => window.removeEventListener(PREVIEW_EVENT, h);
  }, [symbol]);

  useEffect(() => {
    setNow(new Date());
    const tick = setInterval(() => setNow(new Date()), 1000);
    const load = async () => {
      try {
        const [p, pf, m] = await Promise.all(["/api/positions", "/api/portfolio", "/api/market"].map((u) => fetch(u, { cache: "no-store" }).then((r) => (r.ok ? r.json() : null))));
        if (p?.positions) setPositions(p.positions);
        if (Array.isArray(pf?.open_positions)) setOpenPositions(pf.open_positions);
        if (m?.snapshots) setMarket(m.snapshots);
      } catch { /* keep last good data */ }
    };
    const poll = setInterval(load, 15000);
    return () => { clearInterval(tick); clearInterval(poll); };
  }, []);

  const px = useMemo(() => new Map(market.map((m) => [String(m.symbol).toUpperCase(), m.price === null || m.price === undefined ? null : Number(m.price)])), [market]);
  const vix = px.get("VIX") ?? null;
  const live = useMemo(() => activeOptionStrategies(positions, openPositions).map((p, i): Model => {
    const legs = legsFromPosition(p);
    return { key: `${p.symbol}:${i}`, title: String(p.strategy_name ?? p.symbol ?? "Option"), underlying: underlyingOf(p), legs, dte: Number(p.dte ?? 0),
      iv: legIv(legs) ?? (p.iv ? Number(p.iv) : null), net: p.net_debit_credit === null || p.net_debit_credit === undefined ? null : Number(p.net_debit_credit), netType: p.net_type ? String(p.net_type) : null, preview: false };
  }).filter((m) => m.legs.length && (!symbol || m.underlying === symbol)), [positions, openPositions, symbol]);
  const presets = useMemo(() => whatIfPresets(px.get("SPY"), px.get("QQQ"), vix), [px, vix]);
  const preset: WhatIfPreset = presets.find((p) => p.id === presetId) ?? presets[0];
  useEffect(() => { setEdit({ legs: preset.legs.map((l) => ({ ...l })), dte: preset.dte, iv: preset.iv, qty: 1 }); }, [presetId]); // eslint-disable-line react-hooks/exhaustive-deps

  const previewing = !ext && !live.length;
  const model: Model | null = ext
    ? { key: `ext:${ext.title}`, title: ext.title, underlying: ext.underlying, legs: ext.legs, dte: ext.dte, iv: ext.iv, net: null, netType: null, preview: true }
    : previewing
    ? edit && { key: preset.id, title: `${preset.name} · What-If`, underlying: preset.underlying, legs: edit.legs.map((l) => ({ ...l, qty: edit.qty })), dte: edit.dte, iv: edit.iv, net: null, netType: null, preview: true }
    : live[Math.min(sel, live.length - 1)];
  const spot = model ? px.get(model.underlying) ?? (ext ? ext.spot : previewing ? preset.spot : null) : null;
  const iv = model?.iv ?? defaultIv(vix);
  const a = useMemo(() => model && analyzeStrategy(model.legs, { spot, dte: model.dte, iv, net: model.net, netType: model.netType, steps: 160 }), [model, spot, iv]);
  const heat = useMemo(() => model && timeDecayHeatmap(model.legs, { spot, dte: model.dte, iv, net: model.net, netType: model.netType, rows: 9 }), [model, spot, iv]);
  const cd = now ? flatCloseoutCountdown(now) : null;

  const geo = useMemo(() => {
    if (!a || !a.points.length) return null;
    const val = (p: Row, k: "e" | "c") => (mode === "pct" ? Number((k === "e" ? p.expirationPct : p.currentPct) ?? 0) : k === "e" ? p.expirationPnl : p.currentPnl);
    const ys = a.points.flatMap((p) => [val(p, "e"), val(p, "c")]);
    let lo = Math.min(0, ...ys), hi = Math.max(0, ...ys); const pad = (hi - lo) * 0.08 || 1; lo -= pad; hi += pad;
    const p0 = a.points[0].price, p1 = a.points[a.points.length - 1].price;
    const x = (v: number) => PAD.l + ((v - p0) / (p1 - p0)) * (W - PAD.l - PAD.r);
    const y = (v: number) => PAD.t + (1 - (v - lo) / (hi - lo)) * (H - PAD.t - PAD.b);
    const path = (k: "e" | "c") => a.points.map((p, i) => `${i ? "L" : "M"}${x(p.price).toFixed(1)},${y(val(p, k)).toFixed(1)}`).join("");
    const area = `${path("e")}L${x(p1)},${y(0)}L${x(p0)},${y(0)}Z`;
    return { x, y, val, exp: path("e"), cur: path("c"), area, p0, p1, lo, hi };
  }, [a, mode]);

  const scrub = (cx: number) => {
    const el = ref.current; if (!el || !geo || !a) return;
    const r = el.getBoundingClientRect(), sx = ((cx - r.left) / r.width) * W;
    const i = Math.round(((sx - PAD.l) / (W - PAD.l - PAD.r)) * (a.points.length - 1));
    setHover(Math.max(0, Math.min(a.points.length - 1, i)));
  };
  const hp = hover !== null && a ? a.points[hover] : null;
  const fmtY = (v: number) => (mode === "pct" ? `${v.toFixed(0)}%` : usd(v).replace(".00", ""));
  const setLeg = (i: number, patch: Partial<PayoffLeg>) => setEdit((e) => e && { ...e, legs: e.legs.map((l, j) => (j === i ? { ...l, ...patch } : l)) });

  if (symbol && !live.length && !ext) return null; // ticker pages only show real positions, never the What-If preview
  return (
    <section className="card" id="payoff"><h2>Options Payoff · Expiration &amp; T+0</h2>
      <div className="row" style={{ flexWrap: "wrap" }}>
        <div className="chips">
          {model && <span className="chip acc">{model.dte <= 0 ? "0DTE" : `${model.dte} DTE`}</span>}
          <span className={`chip ${cd?.flat ? "warn" : cd?.rth ? "ok" : "dim"}`}>{cd ? cd.label : "—"}</span>
          {previewing && <span className="chip warn">What-If preview · no live position</span>}
          {ext && <span className="chip acc">Chain preview · {ext.title}</span>}
          {ext && <button className="pill" onClick={() => { setExt(null); setHover(null); }}>✕ Exit preview</button>}
          <span className="chip dim">IV {pct(iv * 100, 1, false)}{model?.iv ? "" : vix ? " (VIX)" : " (default)"}</span>
        </div>
        <div className="seg compact"><button className={mode === "usd" ? "on" : ""} onClick={() => setMode("usd")}>$</button><button className={mode === "pct" ? "on" : ""} onClick={() => setMode("pct")}>%</button></div>
      </div>
      {!ext && !previewing && live.length > 1 && <div className="pills">{live.map((m, i) => <button key={m.key} className={`pill ${i === sel ? "on" : ""}`} onClick={() => { setSel(i); setHover(null); }}>{m.title}</button>)}</div>}
      {previewing && <div className="pills wi-fade">{presets.map((p) => <button key={p.id} className={`pill ${p.id === preset.id ? "on" : ""}`} onClick={() => { setPresetId(p.id); setHover(null); }}>{p.name}</button>)}</div>}
      {model && a && geo ? (<>
        <div className="statstrip">
          <div><small>Max profit</small><b className="up">{a.maxProfit === null ? "Unlimited" : usd(a.maxProfit)}</b></div>
          <div><small>Max loss</small><b className="down">{a.maxLoss === null ? "Unlimited" : usd(a.maxLoss)}</b></div>
          <div><small>R:R</small><b>{a.riskRewardRatio === null ? "—" : `${n(a.riskRewardRatio)} : 1`}</b></div>
          <div><small>Breakeven</small><b>{a.breakevens.length ? a.breakevens.map((b) => n(b)).join(" / ") : "—"}</b></div>
          <div><small>{a.netCost < 0 ? "Net credit" : "Net debit"}</small><b>{usd(Math.abs(a.netCost))}</b></div>
        </div>
        <GreeksMeter legs={model.legs} underlying={spot} iv={iv} dte={model.dte} />
        <svg ref={ref} viewBox={`0 0 ${W} ${H}`} className="mc-svg" role="img" aria-label="Options payoff diagram"
          onMouseMove={(e) => scrub(e.clientX)} onMouseLeave={() => setHover(null)}
          onTouchStart={(e) => scrub(e.touches[0].clientX)} onTouchMove={(e) => scrub(e.touches[0].clientX)} onTouchEnd={() => setHover(null)}>
          <defs>
            <clipPath id="pf-up"><rect x={0} y={0} width={W} height={geo.y(0)} /></clipPath>
            <clipPath id="pf-dn"><rect x={0} y={geo.y(0)} width={W} height={H} /></clipPath>
          </defs>
          {[geo.lo, (geo.lo + geo.hi) / 2, geo.hi].map((v, i) => <text key={i} x={PAD.l - 6} y={geo.y(v) + 3} fill="#8a8a94" fontSize={10} textAnchor="end">{fmtY(v)}</text>)}
          <path d={geo.area} fill="#34d399" opacity={0.18} clipPath="url(#pf-up)" />
          <path d={geo.area} fill="#f87171" opacity={0.18} clipPath="url(#pf-dn)" />
          <line x1={PAD.l} x2={W - PAD.r} y1={geo.y(0)} y2={geo.y(0)} stroke="#3a3a42" />
          {a.breakevens.map((b) => (<g key={b}><line x1={geo.x(b)} x2={geo.x(b)} y1={PAD.t} y2={H - PAD.b} stroke="#fbbf24" strokeDasharray="4 4" opacity={0.8} />
            <text x={geo.x(b)} y={H - 6} fill="#fbbf24" fontSize={10} textAnchor="middle">BE {n(b)}</text></g>))}
          {spot !== null && spot >= geo.p0 && spot <= geo.p1 && (<g><line x1={geo.x(spot)} x2={geo.x(spot)} y1={PAD.t} y2={H - PAD.b} stroke="#60a5fa" />
            <text x={geo.x(spot) + 4} y={PAD.t + 10} fill="#60a5fa" fontSize={10}>{model.underlying} {n(spot)}</text></g>)}
          <path d={geo.cur} fill="none" stroke="#60a5fa" strokeWidth={1.5} strokeDasharray="5 3" />
          <path d={geo.exp} fill="none" stroke="#e8e8ec" strokeWidth={2} strokeLinejoin="round" />
          {hp && (<g><line x1={geo.x(hp.price)} x2={geo.x(hp.price)} y1={PAD.t} y2={H - PAD.b} stroke="#8a8a94" />
            <circle cx={geo.x(hp.price)} cy={geo.y(geo.val(hp, "e"))} r={4} fill={hp.expirationPnl >= 0 ? "#34d399" : "#f87171"} stroke="#000" />
            <circle cx={geo.x(hp.price)} cy={geo.y(geo.val(hp, "c"))} r={3} fill="#60a5fa" stroke="#000" /></g>)}
        </svg>
        <div className="mc-tip">{hp ? (<><span>{model.underlying} <b>{n(hp.price)}</b></span>
          <span>Exp P&amp;L <b className={pnlCls(hp.expirationPnl)}>{usd(hp.expirationPnl)}{hp.expirationPct !== null ? ` (${pct(hp.expirationPct, 1)})` : ""}</b></span>
          <span>T+0 P&amp;L <b className={pnlCls(hp.currentPnl)}>{usd(hp.currentPnl)}{hp.currentPct !== null ? ` (${pct(hp.currentPct, 1)})` : ""}</b></span></>)
          : <span>Solid = expiration · dashed = T+0 (Black-Scholes). Hover to scrub.</span>}</div>
        {heat && (<><h3>Time-decay heatmap</h3>
          <table className="heat"><thead><tr><th>{model.underlying}</th>{heat.columns.map((c) => <th key={c.label}>{c.label}{c.dte > 0 && c.dte >= 1 ? ` · ${n(c.dte, 0)}d` : ""}</th>)}</tr></thead>
            <tbody>{heat.rows.map((r) => (<tr key={r.price}><td>{n(r.price)}</td>{r.cells.map((c) => (
              <td key={c.label} style={{ background: c.heat >= 0 ? `rgba(52,211,153,${(Math.abs(c.heat) * 0.55).toFixed(2)})` : `rgba(248,113,113,${(Math.abs(c.heat) * 0.55).toFixed(2)})` }}>{usd(c.pnl).replace(".00", "")}</td>))}</tr>))}</tbody></table></>)}
        {previewing && edit && (<div className="tp-body wi-fade"><b className="small">What-If controls</b>
          <div className="rgrid">{edit.legs.map((l, i) => (<label key={i} className="wi-ctl"><small>{l.side.toUpperCase()} {l.option_type.toUpperCase()} strike</small>
            <span className="stepper"><button onClick={() => setLeg(i, { strike: l.strike - 1 })}>−</button><b>{n(l.strike, 0)}</b><button onClick={() => setLeg(i, { strike: l.strike + 1 })}>+</button></span>
            <small>Premium {n(l.entry_price)}</small>
            <input type="range" min={0} max={Math.max(5, (l.entry_price ?? 1) * 3)} step={0.05} value={l.entry_price ?? 0} onChange={(e) => setLeg(i, { entry_price: Number(e.target.value) })} /></label>))}
            <label className="wi-ctl"><small>Qty</small><span className="stepper"><button onClick={() => setEdit({ ...edit, qty: Math.max(1, edit.qty - 1) })}>−</button><b>{edit.qty}</b><button onClick={() => setEdit({ ...edit, qty: edit.qty + 1 })}>+</button></span></label>
            <label className="wi-ctl"><small>DTE {edit.dte}d</small><input type="range" min={0} max={60} step={1} value={edit.dte} onChange={(e) => setEdit({ ...edit, dte: Number(e.target.value) })} /></label>
            <label className="wi-ctl"><small>IV {(edit.iv * 100).toFixed(0)}%</small><input type="range" min={0.05} max={1.2} step={0.01} value={edit.iv} onChange={(e) => setEdit({ ...edit, iv: Number(e.target.value) })} /></label>
          </div>
          {edit.qty >= 2 && (() => { const net = Math.abs(edit.legs.reduce((t, l) => t + (l.side === "buy" ? 1 : -1) * (l.entry_price ?? 0), 0));
            const mark = Math.abs(edit.legs.reduce((t, l) => t + (l.side === "buy" ? 1 : -1) * (l.mark_price ?? l.entry_price ?? 0), 0));
            return net > 0 ? <HouseMoneyTracker key={`${preset.id}:${edit.qty}`} qty={edit.qty} avgEntry={net} mark={mark} isOption /> : null; })()}
          <small className="dim">Hypothetical preview from theoretical prices. Not a trade and not recorded anywhere.</small></div>)}
      </>) : <div className="banner">Loading payoff…</div>}
    </section>
  );
}
