"use client";
import { InfoPopover } from "./PlaybookGuide";
import { useState } from "react";
import { n, usd, type Row } from "./format";
import { C, pillStyle, tint } from "./ui";

/** Self-contained house-money math (mirrors the Round 4 contract / lib/houseMoney). */
export function houseMoneyPlan(p: { qty: number; avgEntry: number; isOption: boolean; trimQty?: number; scaled_out?: boolean; initial_cost_recovered?: boolean }) {
  const qty = Math.max(0, Math.floor(Math.abs(p.qty)));
  const multiplier = p.isOption ? 100 : 1;
  const def = Math.ceil(qty / 2);
  const trimQty = qty >= 2 ? Math.min(qty - 1, Math.max(1, Math.round(p.trimQty ?? def))) : qty;
  const entry = Math.abs(p.avgEntry);
  const totalCostBasis = entry * qty * multiplier;
  const trimTargetPrice = trimQty > 0 ? (entry * qty) / trimQty : null;
  return { qty, multiplier, trimQty, defaultTrim: def, totalCostBasis, trimTargetPrice, remainingRunners: Math.max(0, qty - trimQty),
    riskFreeRunner: qty >= 1 && p.initial_cost_recovered === true };
}
export const houseMoneyEligible = (p: Row) => Number(p.qty)>=1 && (Number(p.qty)>=2 || p.initial_cost_recovered===true) && !/short|sell|credit/i.test([p.side,p.net_type,p.strategy_name,p.strategy].join(" ")) && !(Number(p.net_debit_credit)<0) && !(p.legs?.length>1) && !/sell|short/i.test(p.legs?.[0]?.side??"");

/** Scale-out stepper: trim N contracts at target to recover 100% of cost, ride the rest risk-free. */
export function HouseMoneyTracker({ qty, avgEntry, mark, isOption, scaledOut, costRecovered, contractsTrimmed, compact }:
  { qty: number; avgEntry: number | null; mark: number | null; isOption: boolean; scaledOut?: boolean; costRecovered?: boolean; contractsTrimmed?: number | null; compact?: boolean }) {
  const [trim, setTrim] = useState<number | null>(null);
  if (!(qty>=1) || (!costRecovered && (!(Number(avgEntry)>0)||!Number.isFinite(Number(avgEntry))))) return null;
  const plan = houseMoneyPlan({ qty, avgEntry: Number(avgEntry), isOption, trimQty: trim ?? undefined, scaled_out: scaledOut, initial_cost_recovered: costRecovered });
  const unit = isOption ? "contract" : "share";
  const entry = Math.abs(Number(avgEntry));
  const tgt = plan.trimTargetPrice;
  const prog = mark == null || tgt == null || tgt <= entry ? null : Math.max(0, Math.min(100, ((Math.abs(mark) - entry) / (tgt - entry)) * 100));
  const hit = prog !== null && prog >= 100;
  return (
    <div style={{ background: C.bg, border: `1px solid ${plan.riskFreeRunner ? tint(C.up, 0.45) : C.line}`, borderRadius: 10, padding: compact ? 8 : 10, marginTop: 8, display: "grid", gap: 6, fontSize: 12 }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 6, flexWrap: "wrap" }}>
        <b style={{ color: C.text, fontSize: 12, letterSpacing: 0.2 }}>House-Money Scale-Out <InfoPopover topicId="momentum"/></b>
        {plan.riskFreeRunner ? <span style={pillStyle(C.up, true)}>✓ Risk-Free Runner</span>
          : hit ? <span style={pillStyle(C.up)}>Trim target reached</span> : <span style={pillStyle(C.amber)}>Armed</span>}
      </div>
      {plan.riskFreeRunner ? (
        <div style={{ color: C.dim }}><b style={{ color: C.text }}>Cost-basis recovery</b> · Executed trim · Initial cost recovered{contractsTrimmed ? ` · trimmed ${contractsTrimmed} ${unit}${contractsTrimmed > 1 ? "s" : ""}` : ""}. Remaining {plan.qty} {unit}{plan.qty === 1 ? "" : "s"} ride on house money. Remaining capital at risk: $0.</div>
      ) : plan.qty >= 2 ? (<>
        <div style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
          <span style={{ color: C.dim }}>Proposed trim</span>
          <span className="stepper"><button aria-label="Trim fewer" disabled={plan.trimQty <= 1} onClick={() => setTrim(plan.trimQty - 1)}>−</button>
            <b>{plan.trimQty}</b><button aria-label="Trim more" disabled={plan.trimQty >= plan.qty - 1} onClick={() => setTrim(plan.trimQty + 1)}>+</button></span>
          <span style={{ color: C.dim }}>of {plan.qty} @</span>
          <b style={{ color: C.up, fontSize: 14, fontVariantNumeric: "tabular-nums" }}>{n(tgt)}</b>
        </div>
        <div style={{ display: "grid", gridTemplateColumns: "repeat(3, minmax(0,1fr))", gap: 6 }}>
          <div><small style={{ color: C.mute, display: "block" }}>Remaining capital at risk</small><b>{usd(plan.totalCostBasis)}</b></div>
          <div><small style={{ color: C.mute, display: "block" }}>Runners left</small><b>{plan.remainingRunners}</b></div>
          <div><small style={{ color: C.mute, display: "block" }}>Mark</small><b>{n(mark)}</b></div>
        </div>
        <div aria-label="Progress to trim target" style={{ position: "relative", height: 6, borderRadius: 6, background: C.line, overflow: "hidden" }}>
          <div style={{ width: `${prog ?? 0}%`, height: "100%", background: hit ? C.up : `linear-gradient(90deg, ${tint(C.amber, 0.7)}, ${C.up})`, transition: "width .4s" }} /></div>
        <div style={{ display: "flex", justifyContent: "space-between", color: C.mute, fontSize: 11 }}>
          <span>Entry {n(entry)}</span><span>{prog === null ? "Mark unavailable" : `${n(prog, 0)}% to target`}</span><span>Target {n(tgt)}</span></div>
      </>) : null}
    </div>
  );
}
