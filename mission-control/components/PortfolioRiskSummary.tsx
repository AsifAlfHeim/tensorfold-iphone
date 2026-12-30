"use client";
import { useEffect, useState } from "react";
import { riskSummary, zeroDteCloseout } from "@/lib/round10";
import { usd, pnlCls, type Row } from "./format";

/** Authoritative daily risk: 25% equity-loss floor vs day-start, separate from open-position stress, plus 0DTE-only closeout. */
export function PortfolioRiskSummary({ initialAccount, initialRisk, initialPositions = [] }: { initialAccount: Row | null; initialRisk: Row | null; initialPositions?: Row[] }) {
  const [now, setNow] = useState<Date | null>(null);
  useEffect(() => { setNow(new Date()); const id = setInterval(() => setNow(new Date()), 1000); return () => clearInterval(id); }, []);
  const a = initialAccount, cap = initialRisk?.daily_loss_cap;
  const unavailable = !initialRisk || initialRisk.available === false || initialRisk.stale === true;
  const dayPnl = a?.day_pnl ?? (a && (a.day_realized_pnl != null || a.day_unrealized_pnl != null) ? Number(a.day_realized_pnl ?? 0) + Number(a.day_unrealized_pnl ?? 0) : null);
  const start = cap?.session_open_equity ?? cap?.day_start_equity ?? a?.day_start_equity ?? (a?.total_equity != null ? Number(a.total_equity) - Number(dayPnl ?? 0) : null);
  const s = unavailable ? null : riskSummary({ dayStartEquity: start == null ? null : Number(start), equity: a?.total_equity ?? null, netPnl: dayPnl,
    openStressLoss: initialRisk?.open_stress_loss_usd ?? null });
  const z = now ? zeroDteCloseout(initialPositions as never[], now, { complete: initialRisk?.positions_complete !== false, expectedCount: Number(a?.open_positions_count ?? 0) }) : null;
  const unavailableReason = initialRisk?.stale
    ? "Risk unavailable — sync stale"
    : Array.isArray(initialRisk?.missing_fields) && initialRisk.missing_fields.length > 0
      ? `Risk unavailable — missing ${initialRisk.missing_fields.join(", ")}`
      : "Risk unavailable";
  return <section className="card risk-summary" id="pf-risk" aria-label="Daily risk summary"><h2>Daily Risk</h2>
    {unavailable ? <div className="banner">{unavailableReason}</div> : !s ? <div className="banner">Day-start equity unavailable</div> : <>
      <div className="kv">
        <span>Day-start equity</span><b>{usd(s.dayStartEquity)}</b>
        <span>25% daily loss limit</span><b>{usd(s.limitUsd)}</b>
        <span>Hard equity floor (75%)</span><b>{usd(s.floorUsd)}</b>
        <span>Today&apos;s net P&amp;L</span><b className={pnlCls(s.netPnl)}>{usd(s.netPnl)}</b>
        <span>Distance to floor</span><b className={s.breached ? "down" : ""}>{usd(s.distanceToFloor)} <em>({s.distancePct.toFixed(0)}% of limit)</em></b>
      </div>
      <h3>Open-position stress risk</h3>
      <div className="kv"><span>Open-position stress loss</span><b className={s.stressExceedsBuffer ? "stress-warn" : ""}>{s.openStressLoss == null ? "—" : usd(s.openStressLoss)}</b></div>
      <small className={s.stressExceedsBuffer ? "stress-warn" : "dim"}>{s.stressNote}. Stress is a scenario, not realized daily loss.</small>
    </>}
    <h3>0DTE Closeout</h3>
    <div data-testid="zero-dte">{z ? z.label : "3:20 PM ET"}{z?.swingLabel ? <small className="dim"> · {z.swingLabel}</small> : null}</div>
  </section>;
}
