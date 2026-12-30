"use client";
import { useEffect, useState } from "react";
import { phasesFor, countdown, sessionPhase } from "@/lib/sessionPhase";

/** Live ET session timeline: active phase, progress fill, countdown to next transition. */
export function SessionPhaseBar() {
  const [now, setNow] = useState<Date | null>(null);
  useEffect(() => { const t = () => setNow(new Date()); t(); const id = setInterval(t, 1000); return () => clearInterval(id); }, []);
  if (!now) return null;
  const s = sessionPhase(now);
  return <div className="phasebar" role="group" aria-label="Session phase">
    <div className="phase-track">{phasesFor(now).map((p, i) => <span key={p.id} className={`phase ${i === s.index ? "on" : i < s.index ? "done" : ""}`}>
      {i === s.index && <u style={{ width: `${s.progressPct}%` }} />}<small>{p.label}</small></span>)}</div>
    <small className="dim">{s.label}{s.secondsToNext != null && s.nextLabel ? ` · ${s.nextLabel} in ${countdown(s.secondsToNext)}` : ""}</small>
  </div>;
}
