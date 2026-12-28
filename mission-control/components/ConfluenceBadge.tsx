"use client";
import { confidenceLabel, CONFIDENCE_DEFINITION } from "@/lib/round10";
import { formatLabel } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { indicatorId } from "./playbookData";
import { useEffect, useMemo, useRef, useState } from "react";
import { computeConfluence, type ConfluenceInput, type ConfluenceResult } from "@/lib/confluence";
import { C, pillStyle, tint } from "./ui";

const CYAN = "#22d3ee";
export const gradeColor = (g: ConfluenceResult["grade"]) => (g === "A+" || g === "A" ? C.up : g === "B+" ? CYAN : g === "B" ? C.amber : C.mute);
const stCol = (s: string) => (s === "bullish" ? C.up : s === "bearish" ? C.down : C.mute);

/** Compact grade + score pill with tap-to-inspect factor breakdown. */
export function ConfluenceBadge({ input, align = "left" }: { input: ConfluenceInput; align?: "left" | "right" }) {
  const r = useMemo(() => computeConfluence({...input,rvol:Number(input.rvol)>0?input.rvol:null,vwap:Number(input.vwap)>0?input.vwap:null,vix:Number(input.vix)>0?input.vix:null}), [input]);
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLSpanElement | null>(null);
  useEffect(() => {
    if (!open) return;
    const h = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)&&!(e.target as Element).closest("dialog")) setOpen(false); };
    const k = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("mousedown", h); window.addEventListener("keydown", k);
    return () => { document.removeEventListener("mousedown", h); window.removeEventListener("keydown", k); };
  }, [open]);
  if(!(Number(input.price)>0) || !Number.isFinite(Number(input.price)) || (input.orbHigh!=null && input.orbLow!=null && input.orbHigh<=input.orbLow))return <span className="dim">— <InfoPopover topicId="confluence"/></span>;
  const col = gradeColor(r.grade);
  return (
    <span ref={ref} style={{ position: "relative", display: "inline-flex" }}>
      <button type="button" onClick={(e) => { e.preventDefault(); e.stopPropagation(); setOpen((v) => !v); }} aria-expanded={open} title={CONFIDENCE_DEFINITION}
        style={{ ...pillStyle(col), cursor: "pointer", fontVariantNumeric: "tabular-nums" }}>
        <b>{confidenceLabel(r.score)}</b><span style={{ color: C.dim }}>&nbsp;· {r.grade}&nbsp;</span><span style={{ color: stCol(r.bias), fontSize: 10 }}>{r.bias === "bullish" ? "▲" : r.bias === "bearish" ? "▼" : "•"}</span></button>
      <InfoPopover topicId="confluence"/>{open && (<div role="dialog" aria-label="Confluence breakdown" style={{ position: "fixed", top: "50%", left:"50%", transform:"translate(-50%,-50%)", maxHeight:"80dvh",overflowY:"auto",zIndex: 40, width:"min(340px,92vw)", padding: 10, borderRadius: 10,
        background: C.card, border: `1px solid ${C.line}`, boxShadow: "0 10px 30px rgba(0,0,0,.5)", display: "grid", gap: 6, textAlign: "left" }}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "baseline" }}>
          <b style={{ color: col, fontSize: 16 }}>{r.grade} · {Math.round(r.score)}/100</b><span style={pillStyle(stCol(r.bias))}>{r.bias}</span></div>
        <small style={{ color: C.dim }}>{formatLabel(r.summary)}</small>
        {r.factors.map((f) => (<div key={f.id} style={{ display: "grid", gap: 2 }}>
          <div style={{ display: "flex", justifyContent: "space-between", fontSize: 12 }}><span style={{ color: C.text }}>{formatLabel(f.label)}{indicatorId(f.label)&&<InfoPopover topicId={indicatorId(f.label)}/>}</span>
            <b style={{ color: stCol(f.status), fontVariantNumeric: "tabular-nums" }}>{f.points}/{f.maxPoints}</b></div>
          <div style={{ height: 4, borderRadius: 999, background: tint(stCol(f.status), 0.15) }}>
            <div style={{ width: `${f.maxPoints ? Math.max(0, Math.min(100, (f.points / f.maxPoints) * 100)) : 0}%`, height: "100%", borderRadius: 999, background: stCol(f.status) }} /></div>
          <small style={{ color: C.mute, fontSize: 10 }}>{formatLabel(f.detail)}</small></div>))}
      </div>)}
    </span>
  );
}
