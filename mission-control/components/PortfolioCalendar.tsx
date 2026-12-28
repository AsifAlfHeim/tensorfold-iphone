"use client";
import {formatLabel} from "./format";
import { useEffect, useState } from "react";
import { TickerLink } from "./TickerLink";
import { n, pct, pnlCls, usd, type Row } from "./format";
import { C, pillStyle, tint } from "./ui";
import { MarketChart } from "./MarketChart";
import { markersFromTrades } from "./tradeMarkers";

type Day = { date: string; realized_pnl: number; realized_pnl_pct: number; trade_count: number; wins: number; losses: number; decisions_count: number;
  has_post_close_brief: boolean; trades: Row[]; decisions: Row[]; post_close_brief: Row | null };
type Payload = { month: string; summary: { net_pnl: number; net_pnl_pct: number; trading_days: number; green_days: number; red_days: number; flat_days: number;
  total_trades: number; wins: number; losses: number; win_rate: number }; days: Day[] };

const nyMonth = () => new Date().toLocaleDateString("en-CA", { timeZone: "America/New_York" }).slice(0, 7);
const shift = (m: string, d: number) => { const [y, mo] = m.split("-").map(Number); const t = new Date(Date.UTC(y, mo - 1 + d, 1)); return `${t.getUTCFullYear()}-${String(t.getUTCMonth() + 1).padStart(2, "0")}`; };
const label = (m: string) => new Date(`${m}-01T12:00:00Z`).toLocaleDateString("en-US", { month: "long", year: "numeric", timeZone: "UTC" });
const short = (v: number) => `${v < 0 ? "-" : v > 0 ? "+" : ""}$${Math.abs(v) >= 1000 ? `${(Math.abs(v) / 1000).toFixed(1)}k` : Math.abs(v).toFixed(0)}`;
const fillTime=(value:unknown)=>value?new Date(String(value)).toLocaleTimeString("en-US",{hour:"numeric",minute:"2-digit",timeZone:"America/New_York"})+" ET":"—";
const txt = (v: unknown) => (v == null ? "" : typeof v === "string" ? v : JSON.stringify(v));

/** TradeZella-style monthly realized P&L heatmap with a day drill-down drawer. */
export function PortfolioCalendar() {
  const [month, setMonth] = useState(nyMonth);
  const [d, setD] = useState<Payload | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [open, setOpen] = useState<Day | null>(null);
  const [replaySym, setReplaySym] = useState<string | null>(null);
  useEffect(() => setReplaySym(null), [open]);
  useEffect(() => {
    let live = true; setErr(null);
    fetch(`/api/portfolio/calendar?month=${month}`, { cache: "no-store", credentials: "same-origin" })
      .then(async (r) => { const j = await r.json().catch(() => null); if (!live) return; if (!r.ok || !j) setErr(j?.error ?? `Calendar unavailable (${r.status})`); else setD(j); })
      .catch(() => live && setErr("Network error"));
    return () => { live = false; };
  }, [month]);
  useEffect(() => { const k = (e: KeyboardEvent) => e.key === "Escape" && setOpen(null); window.addEventListener("keydown", k); return () => window.removeEventListener("keydown", k); }, []);

  const byDate = new Map((d?.month === month ? d.days : []).map((x) => [x.date, x]));
  const [y, mo] = month.split("-").map(Number);
  const first = new Date(Date.UTC(y, mo - 1, 1)).getUTCDay();
  const len = new Date(Date.UTC(y, mo, 0)).getUTCDate();
  const maxAbs = Math.max(1, ...[...byDate.values()].map((x) => Math.abs(x.realized_pnl)));
  const today = new Date().toLocaleDateString("en-CA", { timeZone: "America/New_York" });
  const cells: (string | null)[] = [...Array(first).fill(null), ...Array.from({ length: len }, (_, i) => `${month}-${String(i + 1).padStart(2, "0")}`)];
  while (cells.length % 7) cells.push(null);
  const s = d?.month === month ? d.summary : null;

  return (
    <div style={{ marginTop: 12 }}>
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8, flexWrap: "wrap", marginBottom: 8 }}>
        <div className="seg compact"><button aria-label="Previous month" onClick={() => setMonth(shift(month, -1))}>‹</button>
          <button className="on" onClick={() => setMonth(nyMonth())}>{label(month)}</button>
          <button aria-label="Next month" onClick={() => setMonth(shift(month, 1))}>›</button></div>
        {s && (<div style={{ display: "flex", gap: 10, alignItems: "baseline", flexWrap: "wrap", fontSize: 12 }}>
          <b className={pnlCls(s.net_pnl)} style={{ fontSize: 18 }}>{usd(s.net_pnl)}</b><span className={pnlCls(s.net_pnl_pct)}>{pct(s.net_pnl_pct)}</span>
          <span style={pillStyle(C.up)}>{s.green_days} green</span><span style={pillStyle(C.down)}>{s.red_days} red</span>
          <span style={{ color: C.dim }}>Win rate <b style={{ color: C.text }}>{n(s.win_rate, 0)}%</b> · {s.total_trades} trades</span></div>)}
      </div>
      {err && <div className="banner">{err}</div>}
      <div style={{ display: "grid", gridTemplateColumns: "repeat(7, minmax(0,1fr))", gap: 4 }}>
        {["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].map((w) => <div key={w} style={{ color: C.mute, fontSize: 10, textAlign: "center", textTransform: "uppercase", letterSpacing: 0.6 }}>{w}</div>)}
        {cells.map((date, i) => {
          if (!date) return <div key={`e${i}`} />;
          const x = byDate.get(date); const v = x?.realized_pnl ?? 0; const has = !!x && (x.trade_count > 0 || x.decisions_count > 0 || x.has_post_close_brief);
          const col = v > 0 ? C.up : v < 0 ? C.down : C.mute; const a = x && v !== 0 ? 0.12 + 0.45 * (Math.abs(v) / maxAbs) : 0;
          return (
            <button key={date} onClick={() => has && setOpen(x!)} disabled={!has} aria-label={`${date} ${x ? usd(v) : "no trades"}`}
              style={{ minHeight: 62, textAlign: "left", padding: 5, borderRadius: 8, cursor: has ? "pointer" : "default", display: "flex", flexDirection: "column", gap: 2,
                background: a ? tint(col, a) : C.card, border: `1px solid ${date === today ? C.amber : a ? tint(col, 0.5) : C.line}`, color: C.text }}>
              <span style={{ fontSize: 10, color: C.dim, display: "flex", justifyContent: "space-between", width: "100%" }}>{Number(date.slice(8))}
                {x?.has_post_close_brief && <span title="Post-close brief">●</span>}</span>
              {x && x.trade_count > 0 && (<>
                <b style={{ fontSize: 12, color: v === 0 ? C.text : col, fontVariantNumeric: "tabular-nums" }}>{short(v)}</b>
                <span className="calendar-extra" style={{ fontSize: 10, color: C.dim }}>{pct(x.realized_pnl_pct, 1)} · {x.trade_count}t</span></>)}
            </button>);
        })}
      </div>
      {open && (<div role="dialog" aria-modal="true" onClick={() => setOpen(null)} style={{ position: "fixed", inset: 0, background: "rgba(0,0,0,.55)", zIndex: 50, display: "flex", justifyContent: "flex-end" }}>
        <aside onClick={(e) => e.stopPropagation()} style={{ width: "min(440px, 100%)", height: "100%", overflowY: "auto", background: C.bg, borderLeft: `1px solid ${C.line}`, padding: 16, display: "grid", gap: 12, alignContent: "start" }}>
          <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
            <div><div style={{ color: C.dim, fontSize: 12 }}>{new Date(`${open.date}T12:00:00Z`).toLocaleDateString("en-US", { weekday: "long", month: "short", day: "numeric", timeZone: "UTC" })}</div>
              <b className={pnlCls(open.realized_pnl)} style={{ fontSize: 22 }}>{usd(open.realized_pnl)}</b> <span className={pnlCls(open.realized_pnl_pct)}>{pct(open.realized_pnl_pct)}</span></div>
            <button aria-label="Close" onClick={() => setOpen(null)}>✕</button></div>
          <div className="chips"><span style={pillStyle(C.dim)}>{open.trade_count} trades</span><span style={pillStyle(C.up)}>{open.wins}W</span><span style={pillStyle(C.down)}>{open.losses}L</span></div>
          {(() => {
            const syms = [...new Set([...open.trades, ...open.decisions].map((x) => (x.symbol ? String(x.symbol).toUpperCase() : "")).filter(Boolean))];
            if (!syms.length) return null;
            const sym = replaySym && syms.includes(replaySym) ? replaySym : syms[0];
            return (<section><h3>Trade Replay · 5m</h3>
              {syms.length > 1 && <div className="pills">{syms.map((s) => <button key={s} className={`pill ${s === sym ? "on" : ""}`} onClick={() => setReplaySym(s)}>{s}</button>)}</div>}
              <MarketChart key={`${open.date}:${sym}`} symbol={sym} replayDate={open.date} tradeMarkers={markersFromTrades(open.trades, { symbol: sym })} /></section>);
          })()}
          <section><h3>Trades</h3>{!open.trades.length ? <div className="dim small">No trades.</div> : open.trades.map((t, i) => (
            <div className="pk" key={t.id ?? i}><span><TickerLink symbol={String(t.symbol ?? "")} /> · {formatLabel(t.side ?? t.action)} × {n(t.qty,0)}
              <small>Entry · {usd(t.entry_price??t.price??t.fill_price)} · {fillTime(t.opened_at??t.executed_at)}</small>
              {t.closed_at&&<small>Exit · {usd(t.exit_price)} · {fillTime(t.closed_at)}</small>}
              <small>{formatLabel(t.strategy??t.strategy_name)}</small></span>
              <b className={pnlCls(t.realized_pnl ?? t.pnl)}>{usd(t.realized_pnl ?? t.pnl)}</b></div>))}</section>
          <section><h3>Thought-Process decisions</h3>{!open.decisions.length ? <div className="dim small">No decisions logged.</div> : open.decisions.map((x, i) => (
            <div className="pk" key={x.id ?? i}><span>{x.symbol ? <><TickerLink symbol={String(x.symbol)} /> · </> : null}{formatLabel(x.action ?? x.decision ?? x.title ?? "Decision")}
              <small>{txt(x.rationale ?? x.reasoning ?? x.thesis ?? x.summary)}</small></span>{x.confidence != null && <span style={pillStyle(C.amber)}>{n(Number(x.confidence) <= 1 ? Number(x.confidence) * 100 : x.confidence, 0)}%</span>}</div>))}</section>
          <section><h3>Post-Close Replay</h3>{!open.post_close_brief ? <div className="dim small">No post-close brief for this day.</div> : (
            <div className="tp-body" style={{ whiteSpace: "pre-wrap", fontSize: 13, color: C.text }}>{txt(open.post_close_brief.summary ?? open.post_close_brief.body_md ?? open.post_close_brief.content ?? open.post_close_brief.markdown ?? open.post_close_brief)}</div>)}</section>
        </aside></div>)}
    </div>
  );
}
