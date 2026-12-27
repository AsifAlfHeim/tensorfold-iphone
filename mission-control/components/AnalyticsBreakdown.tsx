"use client";
import { useEffect, useState } from "react";
import type { AnalyticsBreakdown as Payload, AnalyticsBucket } from "@/lib/analyticsBreakdown";
import { C, pillStyle, tint } from "./ui";
import { pnlCls, usd } from "./format";

const rate = (b: AnalyticsBucket) => (b.win_rate === null ? null : b.win_rate <= 1 ? b.win_rate * 100 : b.win_rate);

function Panel({ title, buckets, hideKeys = [] }: { title: string; buckets: AnalyticsBucket[]; hideKeys?: string[] }) {
  const shown = buckets.filter((b) => !hideKeys.includes(b.key) || b.trade_count > 0);
  return (
    <div style={{ background: "#111114", border: `1px solid ${C.line}`, borderRadius: 10, padding: 12, display: "grid", gap: 10, alignContent: "start" }}>
      <b style={{ fontSize: 13 }}>{title}</b>
      {shown.map((b) => { const wr = rate(b); const col = wr === null ? C.mute : wr >= 50 ? C.up : C.down;
        return (<div key={b.key} style={{ display: "grid", gap: 4 }}>
          <div style={{ display: "flex", justifyContent: "space-between", alignItems: "baseline", gap: 8, fontSize: 12 }}>
            <span style={{ color: C.text }}>{b.label}</span>
            <span style={{ display: "flex", gap: 8, alignItems: "baseline", fontVariantNumeric: "tabular-nums" }}>
              <span style={{ color: C.dim }}>{b.trade_count} trade{b.trade_count === 1 ? "" : "s"} · {b.wins}W/{b.losses}L</span>
              <b className={pnlCls(b.net_pnl)}>{usd(b.net_pnl)}</b></span></div>
          <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
            <div style={{ flex: 1, height: 8, borderRadius: 999, background: tint(C.mute, 0.18), overflow: "hidden" }}>
              <div style={{ width: `${wr ?? 0}%`, height: "100%", background: col, borderRadius: 999 }} /></div>
            <span style={{ ...pillStyle(col), minWidth: 44, justifyContent: "center" }}>{wr === null ? "—" : `${wr.toFixed(0)}%`}</span></div>
        </div>); })}
    </div>
  );
}

/** Win/loss by ET time-of-day bucket and day type, from /api/analytics/breakdown. Real closed trades only. */
export function AnalyticsBreakdown() {
  const [d, setD] = useState<Payload | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const r = await fetch("/api/analytics/breakdown", { cache: "no-store", credentials: "same-origin" });
        const j = await r.json().catch(() => null);
        if (!live) return;
        if (!r.ok || !j) setErr(j?.error ?? `Analytics unavailable (${r.status})`); else { setD(j); setErr(null); }
      } catch { if (live) setErr("Network error"); }
    };
    void load(); const t = setInterval(load, 120000);
    return () => { live = false; clearInterval(t); };
  }, []);
  return (
    <div style={{ marginTop: 12 }} id="analytics">
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "baseline" }}><h3 style={{ margin: 0 }}>Win / Loss Analytics</h3>
        {d && <span style={{ color: C.dim, fontSize: 12 }}>{d.total_closed_trades} closed trades</span>}</div>
      {err && !d ? <div className="banner">{err}</div> : !d ? <div className="banner">Loading analytics…</div>
        : d.total_closed_trades === 0 ? <div className="banner">No closed trades yet. Win rates by time of day and day type appear after the first closed trade.</div> : (
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(260px, 1fr))", gap: 10, marginTop: 8 }}>
          <Panel title="By Time of Day (ET)" buckets={d.by_time_of_day} hideKeys={["other"]} />
          <Panel title="By Day Type" buckets={d.by_day_type} hideKeys={["unclassified"]} />
        </div>)}
    </div>
  );
}
