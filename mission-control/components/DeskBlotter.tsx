"use client";
import { useEffect, useState } from "react";
import { pnlCls, usd, type Row } from "./format";

const CATS = [["all", "All"], ["trades", "Trades"], ["signals", "Signals"], ["alerts", "Alerts"], ["system", "System"]] as const;
const SEV: Record<string, string> = { success: "up", warn: "amber", critical: "down", info: "dim" };

/** Unified chronological desk event tape from /api/blotter. */
export function DeskBlotter() {
  const [cat, setCat] = useState<string>("all");
  const [data, setData] = useState<Row | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    const load = () => fetch(`/api/blotter?category=${cat}&limit=60`, { cache: "no-store" }).then(async (r) => { const j = await r.json().catch(() => null); if (!live) return; if (!r.ok || !j) setErr(j?.error ?? `Blotter unavailable (${r.status})`); else { setData(j); setErr(null); } }).catch(() => live && setErr("Network error"));
    void load(); const id = setInterval(() => { if (!document.hidden) void load(); }, 20000);
    return () => { live = false; clearInterval(id); };
  }, [cat]);
  const events: Row[] = data?.events ?? [];
  return <section className="card" id="blotter"><h2>Desk Blotter</h2>
    <div className="pills">{CATS.map(([k, l]) => <button key={k} type="button" className={`pill ${cat === k ? "on" : ""}`} onClick={() => setCat(k)}>{l}<span className="cnt">{data?.counts?.[k] ?? 0}</span></button>)}</div>
    {err && !events.length ? <div className="banner">{err}</div> : !events.length ? <div className="banner">No events yet</div> :
      <ul className="feed blotter">{events.map((e) => <li key={e.id} className={`ev sev-${e.severity}`}>
        <div className="row small"><b className={SEV[e.severity]}>{e.title}</b>{e.pnl_usd != null && <b className={pnlCls(e.pnl_usd)}>{usd(e.pnl_usd)}</b>}</div>
        <small className="dim">{new Date(e.timestamp).toLocaleString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" })} ET · {e.category}{e.detail ? ` · ${e.detail}` : ""}</small></li>)}</ul>}
  </section>;
}
