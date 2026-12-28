"use client";
import { formatLabel } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { useEffect, useState } from "react";
import { computePreservationLadder } from "@/lib/preservationLadder";
import { usd, type Row } from "./format";

/** Daily guardrail bar + Preservation Ladder track ($0 -> equity -> $1,000 -> $5,000). */
export function RiskPreservationLadder({ initialAccount }: { initialAccount: Row | null }) {
  const [account, setAccount] = useState(initialAccount);
  useEffect(() => {
    const load = async () => {
      try { const pf = await fetch("/api/portfolio", { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)); if (pf && "account" in pf) setAccount(pf.account); } catch { /* keep */ }
    };
    const t = setInterval(load, 15000);
    return () => clearInterval(t);
  }, []);
  const l = computePreservationLadder(account);
  if (!l) return (<section className="card" id="ladder"><h2>Risk &amp; Preservation Ladder <InfoPopover topicId="risk"/></h2><div className="banner">Awaiting first Brokerage Manager sync.</div></section>);
  const g = l.guardrail, pos = (v: number) => `${Math.min(100, v<=1000 ? Math.max(0,v/20) : 50+(v-1000)/80)}%`;
  return (
    <section className="card" id="ladder"><h2>Risk &amp; Preservation Ladder <InfoPopover topicId="risk"/></h2>
      <div className="guard">
        <div><small className="dim">Daily loss cap ({g.dailyLossCapPct}%) <InfoPopover topicId="daily"/></small>
          <div className="meter big"><span className={g.usedPct >= 85 ? "hot" : g.usedPct>=70?"caution":""} style={{ width: `${g.usedPct}%` }} /></div>
          <small className={g.breached ? "down" : "dim"}>{usd(g.usedRiskUsd)} used / {usd(g.dailyLossCapUsd)} · {usd(g.remainingUsd)} left{g.breached ? " · STOP TRADING" : ""}</small></div>
        <div><small className="dim">Trade slots <InfoPopover topicId="slots"/></small>
          <div className="slots">{Array.from({ length: Math.max(g.trades.limit, g.trades.count) }, (_, i) => <i key={i} className={i < g.trades.count ? "used" : ""} />)}
            <b className={g.trades.exhausted ? "down" : ""}>{g.trades.count}/{g.trades.limit}</b></div></div>
        <div><small className="dim">Max risk / trade <InfoPopover topicId="risk"/></small>
          <b className="big">{g.maxRisk.minPct !== g.maxRisk.pct ? `${g.maxRisk.minPct}-${g.maxRisk.pct}%` : `${g.maxRisk.pct}%`} = {g.maxRisk.minPct !== g.maxRisk.pct ? `${usd(g.maxRisk.minUsd)}-${usd(g.maxRisk.usd)}` : usd(g.maxRisk.usd)}</b></div>
      </div>
      <div className="track">
        <div className="track-fill" style={{ width: pos(l.equity) }} />
        {l.ladder.milestones.map((m) => (<div key={m.label} className={`tm ${m.kind} ${m.reached ? "on" : ""}`} style={{ left: pos(m.value) }}>
          <i /><small>{m.kind === "current" ? usd(m.value) : m.label}</small></div>))}
      </div>
      <div className="row small"><span className="chip ok">Active: {l.ladder.activeTierName}</span>
        <span className="dim">{l.ladder.nextMilestone === null ? "Top tier reached · preservation mode" : `${usd(l.ladder.distanceToNext)} to ${usd(l.ladder.nextMilestone).replace(".00", "")}`}</span></div>
      <div className="ladder">{l.ladder.tiers.map((t) => (<div key={t.id} className={`rung ${t.active ? "on" : ""}`}><b>{formatLabel(t.name)}<InfoPopover topicId="risk"/></b><small>{t.riskLabel}</small><small>{formatLabel(t.rule)}</small></div>))}</div>
    </section>
  );
}
