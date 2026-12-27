"use client";
import { useEffect, useState } from "react";
import { ThoughtProcess } from "./ThoughtProcess";
import { FeedbackComposer } from "./FeedbackComposer";
import type { Row } from "./format";

const FILTERS = [["all", "All"], ["enter", "Entered"], ["skip", "Skipped"], ["trim", "Trimmed"], ["exit", "Exited"]] as const;
const VERB: Record<string, string> = { enter: "Entered", skip: "Skipped", trim: "Trimmed", exit: "Exited" };
const fmt = (iso: string | null) => (iso ? new Date(iso).toLocaleString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) : "—");

/** Live feed of every trade decision, including skipped setups. */
export function DecisionLog({ initial = [] }: { initial?: Row[] }) {
  const [filter, setFilter] = useState<string>("all");
  const [rows, setRows] = useState<Row[]>(initial);
  const [counts, setCounts] = useState<Row | null>(null);
  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const res = await fetch(`/api/decisions?limit=100${filter === "all" ? "" : `&action=${filter}`}`, { cache: "no-store", credentials: "same-origin" });
        const j = res.ok ? await res.json() : null;
        if (live && j) { setRows(j.decisions ?? []); setCounts(j.counts ?? null); }
      } catch { /* keep last good data */ }
    };
    void load();
    const t = setInterval(load, 20000);
    return () => { live = false; clearInterval(t); };
  }, [filter]);
  return (
    <section className="card" id="decisions"><h2>Decisions</h2>
      <div className="pills">{FILTERS.map(([k, l]) => (
        <button key={k} className={`pill ${k === filter ? "on" : ""}`} onClick={() => setFilter(k)}>{l}{counts ? <span className="cnt">{counts[k] ?? 0}</span> : null}</button>))}</div>
      {!rows.length ? <div className="banner">No decisions logged{filter === "all" ? " yet" : " for this filter"}.</div> : (
        <ol className="feed">{rows.map((d) => (
          <li key={d.id} className={`ev dec-${d.action}`}>
            <div className="row"><b><span className={`act act-${d.action}`}>{VERB[d.action] ?? d.action}</span> {d.symbol}</b><span className="dim small">{fmt(d.timestamp)} ET</span></div>
            <div className="small">{d.rationale}</div>
            <ThoughtProcess tp={d} title="Details" />
            <FeedbackComposer targetType="decision" targetId={String(d.id)} symbol={d.symbol ?? null} />
          </li>))}</ol>)}
    </section>
  );
}
