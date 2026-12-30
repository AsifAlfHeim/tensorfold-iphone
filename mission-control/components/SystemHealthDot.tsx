"use client";
import { useEffect, useRef, useState } from "react";
import type { HealthJumpTarget, SystemHealthSummary } from "@/lib/aiFleet";

export const HEALTH_JUMP_EVENT = "alena:health-jump";
export const dispatchHealthJump = (t: HealthJumpTarget) =>
  window.dispatchEvent(new CustomEvent(HEALTH_JUMP_EVENT, { detail: { tab: t.tab, subtab: t.subtab, account_id: t.account_id } }));

export function SystemHealthDot() {
  const [data, setData] = useState<SystemHealthSummary | null>(null);
  const [err, setErr] = useState(false);
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLSpanElement>(null);
  const load = () => fetch("/api/health-summary", { cache: "no-store" })
    .then((r) => (r.ok ? r.json() : null))
    .then((j: SystemHealthSummary | null) => {
      if (j?.pillars) { setData(j); setErr(false); }
      else setErr(true);
    })
    .catch(() => setErr(true));
  useEffect(() => {
    let live = true;
    const poll = () => fetch("/api/health-summary", { cache: "no-store" })
      .then((r) => (r.ok ? r.json() : null))
      .then((j: SystemHealthSummary | null) => {
        if (!live) return;
        if (j?.pillars) { setData(j); setErr(false); }
        else setErr(true);
      })
      .catch(() => { if (live) setErr(true); });
    void poll();
    const id = setInterval(() => { if (!document.hidden) void poll(); }, 30000);
    return () => { live = false; clearInterval(id); };
  }, []);
  useEffect(() => {
    if (!open) return;
    const close = (e: MouseEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    const esc = (e: KeyboardEvent) => { if (e.key === "Escape") setOpen(false); };
    document.addEventListener("mousedown", close); document.addEventListener("keydown", esc);
    return () => { document.removeEventListener("mousedown", close); document.removeEventListener("keydown", esc); };
  }, [open]);
  const level = data?.overall ?? "unknown";
  const jump = (t: HealthJumpTarget) => { dispatchHealthJump(t); setOpen(false); };
  return (
    <span className="health-wrap" ref={box}>
      <button type="button" className="hdr-btn health-btn" data-testid="system-health-dot" data-level={level}
        aria-label={`System health: ${level}`} aria-expanded={open} onClick={() => setOpen((o) => !o)}>
        <span className={`health-dot ${level}`} aria-hidden="true" />
      </button>
      {open && (
        <div className="health-pop" role="dialog" aria-label="System health">
          <b>System health · {level.toUpperCase()}</b>
          {!data ? (err ? <div className="health-row"><small className="amber">Health check unavailable</small><button type="button" className="hdr-btn" onClick={() => void load()}>Retry</button></div> : <small className="dim">Loading…</small>) : data.pillars.map((p) => (
            <div className="health-row" key={p.name}>
              <span className={`health-dot ${p.level}`} aria-hidden="true" />
              <span><strong>{p.name}</strong><small>{p.detail}</small></span>
              {p.jump_target && <button type="button" className="hdr-btn" onClick={() => jump(p.jump_target as HealthJumpTarget)}>View</button>}
            </div>
          ))}
          {data?.jump_target && <button type="button" className="hdr-btn health-jump" onClick={() => jump(data.jump_target as HealthJumpTarget)}>Jump to issue · {data.jump_target.reason}</button>}
        </div>
      )}
    </span>
  );
}
