"use client";
import { useEffect, useState } from "react";
import { TickerLink } from "./TickerLink";
import { C, pillStyle } from "./ui";

type Ev = { id: string; date: string; time_et: string | null; title: string; category: "macro" | "earnings"; impact: "high" | "medium"; symbol: string | null;
  days_until: number; high_volatility_expected: boolean; description: string | null };
const F = [["all", "All"], ["macro", "Macro"], ["earnings", "Earnings"]] as const;

/** Upcoming macro & earnings catalysts (30 days) with countdowns and volatility flags. */
export function CatalystCalendar({ limit = 12,symbol }: { limit?: number; symbol?:string }) {
  const [type, setType] = useState<(typeof F)[number][0]>("all");
  const [ev, setEv] = useState<Ev[] | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [more, setMore] = useState(false);
  useEffect(() => {
    let live = true;
    const load = () => fetch(`/api/calendar?days=30&type=${type}`, { cache: "no-store", credentials: "same-origin" })
      .then(async (r) => { const j = await r.json().catch(() => null); if (!live) return; if (!r.ok || !Array.isArray(j?.events)) setErr(j?.error ?? `Calendar unavailable (${r.status})`); else { setEv(j.events); setErr(null); } })
      .catch(() => live && setErr("Network error"));
    void load(); const t = setInterval(load, 15 * 60000);
    return () => { live = false; clearInterval(t); };
  }, [type]);
  const list = (ev ?? []).filter(e=>!symbol||e.category==="macro"||e.symbol===symbol).filter((e) => type === "all" || e.category === type)
    .sort((a, b) => a.date.localeCompare(b.date) || String(a.time_et ?? "99").localeCompare(String(b.time_et ?? "99")));
  const shown = more ? list : list.slice(0, limit);
  return (
    <div style={{ marginTop: 10 }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
        <h3 style={{ margin: 0 }}>Catalyst Calendar</h3>
        <div className="pills" style={{ margin: 0 }}>{F.map(([k, l]) => <button key={k} className={`pill ${type === k ? "on" : ""}`} onClick={() => setType(k)}>{l}</button>)}</div>
      </div>
      {err && !ev ? <div className="banner">{err}</div> : !ev ? <div className="dim small">Loading catalysts…</div> : !list.length ? <div className="banner">No upcoming {type === "all" ? "" : type} catalysts in the next 30 days.</div> : (
        <div style={{ display: "grid", gap: 6, marginTop: 8 }}>{shown.map((e) => {
          const cd = e.days_until <= 0 ? "Today" : e.days_until === 1 ? "Tomorrow" : `${e.days_until}d`;
          const cdCol = e.days_until <= 1 ? C.down : e.days_until <= 3 ? C.amber : C.dim;
          return (<div key={e.id} style={{ display: "flex", gap: 10, alignItems: "flex-start", padding: "8px 10px", background: C.bg, border: `1px solid ${e.high_volatility_expected ? "rgba(251,113,133,.35)" : C.line}`, borderRadius: 10 }}>
            <div style={{ minWidth: 64, display: "grid", gap: 3, justifyItems: "start" }}>
              <span style={pillStyle(cdCol)}>{cd}</span>
              <small style={{ color: C.mute, fontSize: 11 }}>{new Date(`${e.date}T12:00:00Z`).toLocaleDateString("en-US", { month: "short", day: "numeric", weekday: "short", timeZone: "UTC" })}</small>
              {e.time_et && <small style={{ color: C.dim, fontSize: 11 }}>{e.time_et} ET</small>}
            </div>
            <div style={{ flex: 1, minWidth: 0, display: "grid", gap: 4 }}>
              <div style={{ display: "flex", gap: 6, alignItems: "center", flexWrap: "wrap" }}>
                {e.symbol && <TickerLink symbol={e.symbol} className="chip tchip">{e.symbol}</TickerLink>}
                <b style={{ color: C.text, fontSize: 13 }}>{e.title}</b></div>
              <div style={{ display: "flex", gap: 5, flexWrap: "wrap" }}>
                <span style={pillStyle(e.category === "macro" ? "#60a5fa" : "#a78bfa")}>{e.category === "macro" ? "Macro" : "Earnings"}</span>
                <span style={pillStyle(e.impact === "high" ? C.down : C.amber)}>{e.impact === "high" ? "High impact" : "Medium"}</span>
                {e.high_volatility_expected && <span style={{ ...pillStyle(C.amber), background: "linear-gradient(90deg, rgba(251,191,36,.18), rgba(251,113,133,.18))" }}>⚡ High-Volatility / Trend Day Expected</span>}
              </div>
              {e.description && <small style={{ color: C.dim }}>{e.description}</small>}
            </div></div>);
        })}
          {list.length > limit && <button className="pill" onClick={() => setMore(!more)}>{more ? "Show less" : `Show all ${list.length}`}</button>}
        </div>)}
    </div>
  );
}
