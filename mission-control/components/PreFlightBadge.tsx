"use client";
import { useState } from "react";
import { preflight, type CheckStatus } from "@/lib/preflight";
import type { Row } from "./format";

const ICON: Record<CheckStatus, string> = { pass: "✓", warn: "!", fail: "✕" };
const CLS: Record<CheckStatus, string> = { pass: "up", warn: "amber", fail: "down" };

/** Compact 5-point guardrail pre-flight; tap to expand all five checks. */
export function PreFlightBadge({ item, account, now }: { item: Row; account: Row | null | undefined; now?: Date }) {
  const [open, setOpen] = useState(false);
  const r = preflight(item, account, now ?? new Date());
  return <div className="preflight">
    <button type="button" className={`chip pf-badge ${CLS[r.status]}`} aria-expanded={open} onClick={() => setOpen((o) => !o)} title="Guardrail pre-flight">
      Pre-flight {r.passed}/5 {r.checks.map((c) => <i key={c.id} className={CLS[c.status]} aria-label={`${c.label}: ${c.status}`}>{ICON[c.status]}</i>)}
    </button>
    {open && <ul className="pf-list">{r.checks.map((c) => <li key={c.id}><b className={CLS[c.status]}>{ICON[c.status]} {c.label}</b><small className="dim">{c.reason}</small></li>)}</ul>}
  </div>;
}
