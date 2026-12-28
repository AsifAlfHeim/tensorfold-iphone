"use client";
import { newsMoveLabel } from "@/lib/round10";
import { useEffect, useState } from "react";
import type { AccuracySummary } from "@/lib/newsAccuracy";
import { TickerLink } from "./TickerLink";
import { ago, n, type Row } from "./format";
import { C, pillStyle } from "./ui";

const rateTxt = (v: number | null) => (v === null ? "—" : `${(v <= 1 ? v * 100 : v).toFixed(0)}%`);
const rateCol = (v: number | null) => (v === null ? C.mute : (v <= 1 ? v * 100 : v) >= 55 ? C.up : (v <= 1 ? v * 100 : v) >= 45 ? C.amber : C.down);
const num = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? null : Number(v));

/** Predicted vs actual outcome badge for one window. */
export function OutcomeBadge({ window, outcome, move }: { window: "15m" | "60m"; outcome: unknown; move: unknown }) {
  const o = outcome === "hit" || outcome === "miss" ? outcome : "pending";
  const col = o === "hit" ? C.up : o === "miss" ? C.down : C.mute;
  const m = num(move);
  return <span style={pillStyle(col)} title={`${window} outcome vs DeepSeek prediction`}>{o === "hit" ? "✓ hit" : o === "miss" ? "✗ miss" : "pending"} · {newsMoveLabel(window, m)}</span>;
}

/** Overall DeepSeek news-edge pill (15m + 60m hit rates). */
export function NewsEdgePill({ s }: { s: AccuracySummary | null }) {
  if (!s) return null;
  return (
    <div style={{ display: "flex", gap: 8, alignItems: "center", flexWrap: "wrap", padding: "8px 10px", borderRadius: 10, background: "#111114", border: `1px solid ${C.line}`, marginBottom: 10 }}>
      <b style={{ fontSize: 13 }}>Overall DeepSeek News Edge</b>
      <span style={pillStyle(rateCol(s.hit_rate_15m))}>15m {rateTxt(s.hit_rate_15m)} <span style={{ color: C.dim, fontWeight: 400 }}>({s.hits_15m}/{s.evaluated_15m} · n={s.evaluated_15m})</span></span>
      <span style={pillStyle(rateCol(s.hit_rate_60m))}>60m {rateTxt(s.hit_rate_60m)} <span style={{ color: C.dim, fontWeight: 400 }}>({s.hits_60m}/{s.evaluated_60m} · n={s.evaluated_60m})</span></span>
      <span style={{ color: C.dim, fontSize: 11 }}>{s.total_scored} scored headlines · hit = predicted direction matches underlying % move after window{!s.evaluated_15m && !s.evaluated_60m ? " · awaiting first evaluation" : ""}</span>
    </div>
  );
}

/** News tab: edge summary + headline cards with predicted vs actual 15m / 60m outcomes. */
export function NewsAccuracyPanel({ initial = [] }: { initial?: Row[] }) {
  const [rows, setRows] = useState<Row[]>(initial);
  const [summary, setSummary] = useState<AccuracySummary | null>(null);
  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const [c, a] = await Promise.all(["/api/catalysts", "/api/news/accuracy"].map((u) => fetch(u, { cache: "no-store", credentials: "same-origin" }).then((r) => (r.ok ? r.json() : null)).catch(() => null)));
        if (!live) return;
        if (Array.isArray(c?.catalysts)) setRows(c.catalysts.slice(0, 12));
        const s = a?.summary ?? c?.accuracy_summary;
        if (s) setSummary(s);
      } catch { /* keep last good */ }
    };
    void load(); const t = setInterval(load, 60000);
    return () => { live = false; clearInterval(t); };
  }, []);
  return (
    <div>
      <NewsEdgePill s={summary} />
      {rows.map((c) => { const scored = c.scored_by || c.score !== null && c.score !== undefined;
        return (<div className="pk" key={c.id}><span>{c.symbol ? <TickerLink symbol={c.symbol} /> : "MKT"} · {c.headline}
          <small>{c.scored_by ?? "unscored"} · score {n(c.score)} · predicted {c.predicted_move_pct === null || c.predicted_move_pct === undefined ? "—" : `${n(c.predicted_move_pct, 1)}%`}{num(c.price_at_alert) !== null ? ` · @ ${n(c.price_at_alert)}` : ""} · {ago(c.published_at)}</small></span>
          {scored && c.symbol && <span className="chips" style={{ flexShrink: 0 }}><OutcomeBadge window="15m" outcome={c.outcome_15m} move={c.move_15m_pct} /><OutcomeBadge window="60m" outcome={c.outcome_60m} move={c.move_60m_pct} /></span>}
        </div>); })}
      {!rows.length && <span className="dim">No headlines</span>}
    </div>
  );
}
