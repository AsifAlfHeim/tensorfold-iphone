"use client";
import { useEffect, useState } from "react";
import { downloadPng, renderCardPng, type CardLine } from "@/lib/pngCard";
import { Fragment } from "react";
import { pct, usd, type Row } from "./format";

export function scorecardLines(s: Row): CardLine[] {
  const tone = (v: number) => (v >= 0 ? "up" : "down") as CardLine["tone"];
  return [
    { label: "Trading P&L", value: `${usd(s.trading_pnl_usd)} (${pct(s.trading_return_pct)})`, tone: tone(s.trading_pnl_usd) },
    { label: "Net deposits", value: usd(s.net_cashflow_usd), tone: "dim" },
    { label: "Trades / win rate", value: `${s.trade_count} · ${pct(s.win_rate_pct, 0, false)}` },
    { label: "Best strategy", value: s.best_strategy ? `${s.best_strategy.name} ${usd(s.best_strategy.pnl_usd)}` : "—" },
    { label: "Worst strategy", value: s.worst_strategy ? `${s.worst_strategy.name} ${usd(s.worst_strategy.pnl_usd)}` : "—" },
    { label: "Live vs Shadow", value: usd(s.live_vs_shadow?.delta_usd), tone: tone(s.live_vs_shadow?.delta_usd ?? 0) },
    { label: "AI spend", value: usd(s.ai_spend?.total_usd), tone: "dim" },
  ];
}

/** Sunday Night Scorecard with week selector and PNG export. */
export function WeeklyScorecard() {
  const [week, setWeek] = useState<string>("");
  const [s, setS] = useState<Row | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    let live = true;
    fetch(`/api/scorecard/weekly${week ? `?week=${week}` : ""}`, { cache: "no-store" }).then(async (r) => { const j = await r.json().catch(() => null); if (!live) return; if (!r.ok || !j) setErr(j?.error ?? `Scorecard unavailable (${r.status})`); else { setS(j); setErr(null); } }).catch(() => live && setErr("Network error"));
    return () => { live = false; };
  }, [week]);
  const save = async () => {
    if (!s) return; setBusy(true);
    try { const r = await fetch("/api/scorecard/weekly", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ week: s.week_start }) }); const j = await r.json().catch(() => null); if (r.ok && j) setS(j); else setErr(j?.error ?? "Save failed"); } finally { setBusy(false); }
  };
  return <section className="card" id="weekly-scorecard"><h2>Sunday Night Scorecard</h2>
    {err && !s ? <div className="banner">{err}</div> : !s ? <div className="banner">Loading scorecard…</div> : <>
      <div className="row small"><select aria-label="Week" value={s.week_start} onChange={(e) => setWeek(e.target.value)}>{(s.available_weeks ?? [s.week_start]).map((w: string) => <option key={w} value={w}>{w}</option>)}</select><b>{s.label}</b></div>
      <div className="kv">{scorecardLines(s).map((l) => <Fragment key={l.label}><span>{l.label}</span><b className={l.tone === "up" ? "up" : l.tone === "down" ? "down" : ""}>{l.value}</b></Fragment>)}</div>
      {s.ai_spend?.by_provider?.length > 0 && <div className="chips">{s.ai_spend.by_provider.map((p: Row) => <span key={p.provider} className="chip">{p.provider} {usd(p.spend_usd)}</span>)}</div>}
      <p className="small dim">{s.summary_note}</p>
      <div className="btns"><button type="button" onClick={() => downloadPng(renderCardPng("Sunday Night Scorecard", s.label, scorecardLines(s)), `alena-week-${s.week_start}.png`)}>Download PNG</button>
        <button type="button" disabled={busy} onClick={() => void save()}>{busy ? "Saving…" : "Save snapshot"}</button></div>
    </>}
  </section>;
}
