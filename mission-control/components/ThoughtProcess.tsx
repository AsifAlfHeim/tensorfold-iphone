"use client";
import { useState } from "react";
import type { TargetType } from "@/lib/feedback";
import { FeedbackComposer } from "./FeedbackComposer";
import {formatLabel,type Row} from "./format";

const label = (k: string) => k.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
const val = (v: unknown) => (v === null || v === undefined ? "—" : typeof v === "number" ? (Number.isInteger(v) ? String(v) : v.toFixed(2)) : typeof v === "object" ? JSON.stringify(v) : String(v));

/** Expandable "Thought Process" card for a trade or decision. */
export function ThoughtProcess({ tp, open: initial = false, title = "Thought Process", feedback }: { tp: Row | null | undefined; open?: boolean; title?: string;
  /** Optional: render a "+ Note" composer inside the expanded body (for cards that don't host their own). */
  feedback?: { targetType: TargetType; targetId: string; symbol?: string | null } }) {
  const [open, setOpen] = useState(initial);
  if (!tp || typeof tp !== "object") return null;
  const triggers: string[] = Array.isArray(tp.technical_triggers) ? tp.technical_triggers : [];
  const risk = tp.risk_math && typeof tp.risk_math === "object" ? (tp.risk_math as Row) : null;
  return (
    <div className={`tp ${open ? "open" : ""}`}>
      <button className="tp-toggle" aria-expanded={open} onClick={() => setOpen(!open)}>{open ? "▾" : "▸"} {title}</button>
      {open && (<div className="tp-body">
        <div className="chips">{tp.day_type && <span className="chip">{formatLabel(tp.day_type)}</span>}{tp.strategy && <span className="chip acc">{formatLabel(tp.strategy)}</span>}</div>
        {tp.catalyst_summary && <div><small className="dim">Catalyst</small><div>{formatLabel(tp.catalyst_summary)}</div></div>}
        {triggers.length > 0 && <div><small className="dim">Technical triggers</small><div className="chips">{triggers.map((t) => <span key={t} className="chip trig">{formatLabel(t)}</span>)}</div></div>}
        {risk && Object.keys(risk).length > 0 && <div><small className="dim">Risk math</small>
          <div className="rgrid">{Object.entries(risk).map(([k, v]) => <div key={k}><small>{label(k)}</small><b>{formatLabel(val(v))}</b></div>)}</div></div>}
        {tp.rationale && <div><small className="dim">Rationale</small><div>{formatLabel(tp.rationale)}</div></div>}
        {tp.post_trade_lesson && <div className="lesson"><small className="dim">Post-trade lesson</small><div>{formatLabel(tp.post_trade_lesson)}</div></div>}
        {feedback && <FeedbackComposer targetType={feedback.targetType} targetId={feedback.targetId} symbol={feedback.symbol} />}
      </div>)}
    </div>
  );
}
