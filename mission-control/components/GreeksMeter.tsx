"use client";
import { InfoPopover } from "./PlaybookGuide";
import { useMemo } from "react";
import { computePositionGreeks, type GreeksSnapshot, type PayoffLeg } from "@/lib/optionsPayoff";
import { C, pillStyle, tint } from "./ui";

const sgn = (v: number, d = 2) => `${v > 0 ? "+" : v < 0 ? "−" : ""}${Math.abs(v).toFixed(d)}`;
const money = (v: number) => `${v > 0 ? "+" : v < 0 ? "−" : ""}$${Math.abs(v).toFixed(2)}`;

/** Live position Greeks + prominent hourly theta-decay meter (positive = working FOR you). */
export function GreeksMeter({ legs, underlying, iv, dte, compact = false, breach=false,valuationDate }: { legs: PayoffLeg[]; underlying: number | null | undefined; iv?: number | null; dte?: number | null; compact?: boolean;breach?:boolean;valuationDate?:Date }) {
  const g: GreeksSnapshot | null = useMemo(() => (legs.length && underlying && underlying > 0
    ? computePositionGreeks(legs, underlying, iv ?? undefined, dte ?? undefined,undefined,valuationDate) : null), [legs, underlying, iv, dte,valuationDate]);
  if (!g) return <div className="dim small"><InfoPopover topicId="greeks"/> {!legs.length?"Incomplete option legs":"Underlying quote unavailable"}</div>;
  const col = breach?C.down:g.thetaDirection === "for" ? C.up : g.thetaDirection === "against" ? C.amber : C.mute;
  const msg = breach?"Guardrail breached":g.thetaDirection === "for" ? "Working FOR you" : g.thetaDirection === "against" ? "Working AGAINST you" : "Theta neutral";
  // Meter fill: |theta/hr| relative to |vega| scale (bounded), purely visual.
  const fill = Math.min(100, Math.max(0, (Math.abs(g.thetaPerHour) / Math.max(1, Math.abs(g.thetaPerHour) + Math.abs(g.vega) / 6.5)) * 100));
  const cell = (k: string, sym: string, v: string, hint: string) => (
    <div title={hint} style={{ display: "grid", gap: 1 }}><small style={{ color: C.mute, fontSize: 10, textTransform: "uppercase", letterSpacing: 0.5 }}>{k}<InfoPopover topicId="greeks"/> <span style={{ color: C.dim,textTransform:'none' }}>{sym}</span></small>
      <b style={{ fontVariantNumeric: "tabular-nums", fontSize: compact ? 13 : 15, color: C.text }}>{v}</b></div>);
  return (
    <div style={{ display: "grid", gap: 8, padding: compact ? 8 : 10, borderRadius: 10, background: "#111114", border: `1px solid ${C.line}` }} aria-label="Live Greeks">
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8, flexWrap: "wrap" }}>
        <div><small style={{ color: C.mute, fontSize: 10, textTransform: "uppercase", letterSpacing: 0.5 }}>Hourly theta decay <InfoPopover topicId="greeks"/></small>
          <div style={{ display: "flex", alignItems: "baseline", gap: 6 }}><b style={{ fontSize: compact ? 18 : 22, color: col, fontVariantNumeric: "tabular-nums" }}>{money(g.thetaPerHour)}/hr</b><small style={{ color: C.dim, fontSize: 10 }}>modeled session decay</small>
            <span className="greeks-msg" style={{...pillStyle(col),whiteSpace:"normal"}}>Theta {msg.replace(/^Working/,"working")}</span></div></div>
        <span style={{ color: C.dim, fontSize: 11 }}>{money(g.thetaPerDay)}/day daily theta · IV {(g.ivUsed * 100).toFixed(0)}% · {g.dteDays <= 0 ? "0DTE" : `${g.dteDays}d`}</span>
      </div>
      <div style={{ height: 6, borderRadius: 999, background: tint(col, 0.15), overflow: "hidden" }} role="meter" aria-valuenow={fill} aria-valuetext={money(g.thetaPerHour)+" per hour"} aria-label="Theta per hour">
        <div style={{ width: `${fill}%`, height: "100%", background: col, borderRadius: 999, transition: "width .3s" }} /></div>
      <div className="greeks-2x2">
        {cell("Delta", "Δ", sgn(g.delta), "$ P&L per $1 move in the underlying")}
        {cell("Gamma", "Γ", sgn(g.gamma, 3), "Change in delta per $1 move")}
        {cell("Vega", "ν", money(g.vega), "$ P&L per 1 vol point")}
        {cell("Theta", "Θ", `${money(g.thetaPerDay)}/day`, "Daily theta; hourly meter above is modeled session decay")}
      </div>
    </div>
  );
}
