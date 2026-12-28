"use client";
import { useEffect, useState } from "react";
import { computeMilestones } from "@/lib/milestones";
import { pct, usd, type Row } from "./format";

/** $254 → $5,000 milestone ladder with HWM badge and drawdown from HWM. */
export function GrowthMilestoneTracker({ equity }: { equity?: number | null }) {
  const [hist, setHist] = useState<Row | null>(null);
  useEffect(() => { fetch("/api/portfolio/history?range=all", { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)).then(setHist).catch(() => {}); }, []);
  const eq = equity ?? hist?.end_equity ?? null;
  const hwmApi = hist?.cashflow_summary?.high_water_mark_usd;
  const m = computeMilestones(eq, [...(hist?.points ?? []).map((p: Row) => Number(p.total_equity)), ...(hwmApi != null ? [Number(hwmApi)] : [])]);
  return <section className="card" id="milestones"><h2>Growth Milestones &amp; High-Water Mark</h2>
    {m.equity == null ? <div className="banner">Awaiting account equity sync</div> : <>
      <div className="row small"><span>Equity <b>{usd(m.equity)}</b></span><span className="chip ok">HWM {usd(m.hwm)}</span>
        <span className={m.drawdownPct < 0 ? "down" : "dim"}>From HWM {pct(m.drawdownPct)}</span></div>
      <div className="ladder">{m.rungs.map((r) => <div key={r.value} className={`rung ${r.reached ? "on" : ""} ${r.current ? "next" : ""}`}>
        <b>{usd(r.value).replace(".00", "")}</b><small>{r.reached ? "Reached" : r.current ? `${usd(m.toNextUsd)} to go` : "Ahead"}</small>
        {r.current && <div className="meter"><span style={{ width: `${m.progressPct}%` }} /></div>}</div>)}</div>
      <small className="dim">{m.next == null ? "All milestones reached." : `Next ${usd(m.next)} · ${usd(m.toNextUsd)} (${pct(m.toNextPct, 1, false)}) away`}</small>
    </>}
  </section>;
}
