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
  if (!l) return (<section className="card" id="ladder" style={{ minWidth: 0, maxWidth: "100%", overflow: "hidden" }}><h2>Risk &amp; Preservation Ladder <InfoPopover topicId="risk"/></h2><div className="banner">Awaiting first Brokerage Manager sync.</div></section>);
  const g = l.guardrail, pos = (v: number) => `${Math.min(100, v<=1000 ? Math.max(0,v/20) : 50+(v-1000)/80)}%`;
  return (
    <section className="card" id="ladder" style={{ minWidth: 0, maxWidth: "100%", overflow: "hidden" }}><h2>Risk &amp; Preservation Ladder <InfoPopover topicId="risk"/></h2>
      <div className="guard">
        <div><small className="dim">Daily loss cap ({g.dailyLossCapPct}%) <InfoPopover topicId="daily"/></small>
          <div className="meter big"><span className={g.usedPct >= 85 ? "hot" : g.usedPct>=70?"caution":""} style={{ width: `${g.usedPct}%` }} /></div>
          <small className={g.breached ? "down" : "dim"}>{usd(g.usedRiskUsd)} used / {usd(g.dailyLossCapUsd)} · {usd(g.remainingUsd)} left{g.breached ? " · STOP TRADING" : ""}</small></div>
        <div><small className="dim">Trades today <InfoPopover topicId="slots"/></small>
          {g.noDailyTradeCap ? (
            <div className="slots" data-testid="ladder-trades" style={{ flexWrap: "wrap", minWidth: 0 }}>
              <b>{g.trades.count} trade{g.trades.count === 1 ? "" : "s"} today · No daily cap</b></div>
          ) : (
            <div className="slots" data-testid="ladder-trades" style={{ flexWrap: "wrap", minWidth: 0 }}>{Array.from({ length: Math.min(9, Math.max(g.trades.limit, g.trades.count)) }, (_, i) => <i key={i} className={i < g.trades.count ? "used" : ""} />)}
              <b className={g.trades.exhausted ? "down" : ""}>{g.trades.count}/{g.trades.limit}</b></div>
          )}</div>
        <div><small className="dim">Buying power <InfoPopover topicId="risk"/></small>
          <b className="big">{g.buyingPower === null ? "—" : usd(g.buyingPower)}</b>
          <small className="dim">{g.openPositions} open position{g.openPositions === 1 ? "" : "s"} · no per-trade cap</small></div>
      </div>
      <div className="track">
        <div className="track-fill" style={{ width: pos(l.equity) }} />
        {l.ladder.milestones.map((m) => (<div key={m.label} className={`tm ${m.kind} ${m.reached ? "on" : ""}`} style={{ left: pos(m.value) }}>
          <i /><small>{m.kind === "current" ? usd(m.value) : m.label}</small></div>))}
      </div>
      <div className="row small"><span className="chip ok">Active: {l.ladder.activeTierName}</span>
        <span className="dim">{l.ladder.nextMilestone === null ? "Top tier reached · preservation mode" : `${usd(l.ladder.distanceToNext)} to ${usd(l.ladder.nextMilestone).replace(".00", "")}`}</span></div>
      <ul className="rules small dim" style={{ margin: "8px 0 0", paddingLeft: 18 }}>
        <li>No per-trade cap and no daily trade-count cap: full buying power across multiple positions, plus hedging and cost-basis averaging.</li>
        <li>Strict {g.dailyLossCapPct}% daily equity loss cap: realized + unrealized drawdown vs day-start equity.</li>
        <li>0DTE flat by 3:20 PM ET (non-0DTE swings may hold past close).</li>
      </ul>
      <div className="ladder">{l.ladder.tiers.map((t) => (<div key={t.id} className={`rung ${t.active ? "on" : ""}`}><b>{formatLabel(t.name)}<InfoPopover topicId="risk"/></b><small>{formatLabel(t.rule)}</small></div>))}</div>
    </section>
  );
}
