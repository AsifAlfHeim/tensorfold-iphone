"use client";
import { useEffect, useState } from "react";
import { closeoutCountdown, positionRisk } from "@/lib/hub";
import { activeOptionStrategies, isOptionPosition, underlyingOf } from "@/lib/options";
import { OptionStrategies } from "./OptionStrategies";
import { GreeksMeter } from "./GreeksMeter";
import { defaultIv, legsFromPosition } from "@/lib/optionsPayoff";
import { HouseMoneyTracker, houseMoneyEligible } from "./HouseMoneyTracker";
import { n, pct, pnlCls, usd, type Row } from "./format";

/** Live Open Positions & Risk Bar, polling /api/positions + /api/portfolio + /api/market (session cookie auth). */
export function PositionsRisk({ initialPositions, initialMarket, initialRisk, initialOpenPositions = [] }: { initialPositions: Row[]; initialMarket: Row[]; initialRisk: Row | null; initialOpenPositions?: Row[] }) {
  const [positions, setPositions] = useState(initialPositions);
  const [market, setMarket] = useState(initialMarket);
  const [risk, setRisk] = useState(initialRisk);
  const [openPositions, setOpenPositions] = useState(initialOpenPositions);
  const [now, setNow] = useState<Date | null>(null);
  useEffect(() => {
    setNow(new Date());
    const tick = setInterval(() => setNow(new Date()), 1000);
    const load = async () => {
      try {
        const [p, pf, m] = await Promise.all(["/api/positions", "/api/portfolio", "/api/market"].map((u) => fetch(u, { cache: "no-store" }).then((r) => (r.ok ? r.json() : null))));
        if (p?.positions) setPositions(p.positions);
        if (pf && "risk" in pf) setRisk(pf.risk);
        if (Array.isArray(pf?.open_positions)) setOpenPositions(pf.open_positions);
        if (m?.snapshots) setMarket(m.snapshots);
      } catch { /* keep last good data */ }
    };
    const poll = setInterval(load, 15000);
    return () => { clearInterval(tick); clearInterval(poll); };
  }, []);
  const px = new Map(market.map((m) => [m.symbol, m.price === null ? null : Number(m.price)]));
  const cd = now ? closeoutCountdown(now) : null;
  const equities = positions.filter((p) => !isOptionPosition(p));
  const options = activeOptionStrategies(positions, openPositions);
  return (
    <section className="card" id="positions"><h2>Live Open Positions &amp; Risk</h2>
      <div className={`countdown ${cd?.state ?? ""}`}>{cd ? cd.label : "—"}</div>
      {risk && (<div className="grid">
        <div><small className="dim">Max risk / trade ({risk.max_risk_per_trade.pct}%)</small><b>{usd(risk.max_risk_per_trade.usd)}</b></div>
        <div><small className="dim">Daily loss cap used</small><b className={risk.daily_loss_cap.breached ? "down" : ""}>{usd(risk.daily_loss_cap.drawdown_usd)} / {usd(risk.daily_loss_cap.cap_usd)}</b></div>
        <div><small className="dim">Trades today</small><b className={risk.daily_trades.exhausted ? "down" : ""}>{risk.daily_trades.count}/{risk.daily_trades.limit}</b></div>
      </div>)}
      {!equities.length && !options.length ? <div className="banner">No open positions. Flat.</div> : (
        <div className="pos">{equities.map((p) => {
          const r = positionRisk(p, px.get(p.symbol) ?? null);
          return (<div className="pc" key={p.id ?? `${p.symbol}:${p.side}`}>
            <div className="row"><b className="sym">{p.symbol}</b><span className="chip">{p.side} · {n(p.qty, 0)}</span></div>
            <div className="kv"><span>Entry</span><b>{n(p.avg_entry)}</b><span>Current</span><b>{n(r.price)}</b>
              <span>Unrealized</span><b className={pnlCls(r.pnl_usd)}>{usd(r.pnl_usd)} ({pct(r.pnl_pct)})</b></div>
            <div className="sbar"><span className="down">{n(p.trailing_stop ?? p.stop_price)}</span>
              {r.progress_pct === null ? <span className="dim">Stop/target not set</span> : <div className="bar"><u /><i style={{ left: `${r.progress_pct}%` }} /></div>}
              <span className="up">{n(p.target_price)}</span></div>
            <div className="chips">{r.house_money === "ready" && <span className="chip ok">House money: scale out half</span>}
              {r.house_money === "armed" && <span className="chip">House-money scale-out armed{p.scale_out_price ? ` @ ${n(p.scale_out_price)}` : ""}</span>}</div>
            {houseMoneyEligible(p) && <HouseMoneyTracker compact qty={Number(p.qty)} avgEntry={p.avg_entry == null ? null : Number(p.avg_entry)} mark={r.price} isOption={false}
              scaledOut={!!p.scaled_out} costRecovered={!!p.initial_cost_recovered} contractsTrimmed={p.contracts_trimmed ?? null} />}
          </div>);
        })}</div>)}
      {options.length > 0 && (<><h3>Options &amp; multi-leg strategies</h3><OptionStrategies items={options} />
        <h3>Live Greeks &amp; theta decay</h3><div className="pos">{(options as Row[]).map((p, i) => {
          const legs = legsFromPosition(p); const u = underlyingOf(p);
          return (<div className="pc" key={`gk:${p.symbol}:${i}`}><div className="row"><b className="sym">{p.strategy_name ?? p.symbol}</b><span className="chip">{u}</span></div>
            <GreeksMeter compact legs={legs} underlying={px.get(u) ?? null} iv={legs.find((l) => l.iv)?.iv ?? (p.iv ? Number(p.iv) : defaultIv(px.get("VIX") ?? null))} dte={p.dte == null ? null : Number(p.dte)} /></div>);
        })}</div>
        {(options as Row[]).filter(houseMoneyEligible).length > 0 && (<><h3>House-money scale-out</h3><div className="pos">{(options as Row[]).filter(houseMoneyEligible).map((p, i) => {
          const entry = p.avg_entry ?? p.entry_price ?? p.net_debit_credit; const mark = p.current_price ?? p.mark_price ?? null;
          return (<div className="pc" key={`hm:${p.symbol}:${i}`}><div className="row"><b className="sym">{p.strategy_name ?? p.symbol}</b><span className="chip">{n(p.qty, 0)} contracts</span></div>
            <HouseMoneyTracker compact qty={Number(p.qty)} avgEntry={entry == null ? null : Number(entry)} mark={mark == null ? null : Number(mark)} isOption
              scaledOut={!!p.scaled_out} costRecovered={!!p.initial_cost_recovered} contractsTrimmed={p.contracts_trimmed ?? null} /></div>);
        })}</div></>)}</>)}
    </section>
  );
}
