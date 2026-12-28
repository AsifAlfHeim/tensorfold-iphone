"use client";
import { formatLabel } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { useEffect, useMemo, useState } from "react";
import type { Brief } from "@/lib/briefs";
import { TickerLink } from "./TickerLink";
import { ago, n, pnlCls, usd } from "./format";

type Payload = { latest_pre_market: Brief | null; latest_post_close: Brief | null; briefs: Brief[] };
const item = (x: unknown) => (typeof x === "string" ? x : x && typeof x === "object" ? String((x as Record<string, unknown>).text ?? (x as Record<string, unknown>).title ?? JSON.stringify(x)) : String(x));
const metric = (m: Record<string, unknown>, ...ks: string[]) => { for (const k of ks) if (m[k] !== undefined && m[k] !== null && m[k] !== "") return m[k]; return null; };
const label = (k: string) => k.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
const regimeCls = (r: string | null) => (!r ? "dim" : /risk.?off|bear|high|volatile|trend_down/i.test(r) ? "warn" : /risk.?on|bull|calm|low|trend_up/i.test(r) ? "ok" : "");
const dateLabel = (d: string) => new Date(`${d}T12:00:00Z`).toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric", timeZone: "UTC" });

function List({ title, xs }: { title: string; xs: unknown[] }) {
  if (!xs.length) return null;
  return (<><h3>{title}</h3><ul className="blist">{xs.map((x, i) => <li key={i}>{formatLabel(item(x))}</li>)}</ul></>);
}

function PreMarket({ b }: { b: Brief | null }) {
  if (!b) return <article className="brief pre"><div className="brief-hd"><b>Pre-Market Game Plan</b><span className="chip dim">9:00 AM ET</span></div>
    <div className="banner">Waiting for 9:00 AM ET Pre-Market Game Plan</div></article>;
  const m = b.metrics, vix = metric(m, "vix", "VIX"), dayType = metric(m, "expected_day_type", "day_type");
  return (
    <article className="brief pre">
      <div className="brief-hd"><b>{formatLabel(b.title)}</b><span className="chip dim">{dateLabel(b.date)} · 9:00 AM ET</span></div>
      <div className="chips">
        {b.regime && <span className={`chip ${regimeCls(b.regime)}`}>Regime: {formatLabel(b.regime)}</span>}
        {vix !== null && <span className="chip warn">VIX <InfoPopover topicId="vix"/> {n(vix)}</span>}
        {dayType !== null && <span className="chip acc">Expected day: {formatLabel(dayType)}</span>}
      </div>
      {b.summary && <p className="cat">{formatLabel(b.summary)}</p>}
      <List title="Macro & news catalysts" xs={b.bullets} />
      {b.focus_symbols.length > 0 && (<><h3>Focus tickers</h3><div className="chips">{b.focus_symbols.map((s) => <TickerLink key={s} symbol={s} className="chip tchip" />)}</div></>)}
      <List title="Notes" xs={b.lessons} />
      <div className="dim small">{formatLabel(b.source)} · updated {ago(b.updated_at)}</div>
    </article>
  );
}

function PostClose({ b }: { b: Brief | null }) {
  if (!b) return <article className="brief post"><div className="brief-hd"><b>Post-Close Replay</b><span className="chip dim">3:25 PM ET</span></div>
    <div className="banner">Waiting for 3:25 PM ET Post-Close Replay</div></article>;
  const m = b.metrics;
  const pnl = metric(m, "realized_pnl", "day_realized_pnl", "pnl"), trades = metric(m, "trades", "trades_count", "daily_trades_count");
  const wr = metric(m, "win_rate", "win_rate_pct");
  const shown = new Set(["realized_pnl", "day_realized_pnl", "pnl", "trades", "trades_count", "daily_trades_count", "win_rate", "win_rate_pct"]);
  const extra = Object.entries(m).filter(([k, v]) => !shown.has(k) && (typeof v === "number" || typeof v === "string"));
  const worked = Array.isArray(m.what_worked) ? m.what_worked : [], failed = Array.isArray(m.what_failed) ? m.what_failed : [];
  return (
    <article className="brief post">
      <div className="brief-hd"><b>{formatLabel(b.title)}</b><span className="chip dim">{dateLabel(b.date)} · 3:25 PM ET</span></div>
      <div className="statstrip sub">
        <div><small>Realized P&amp;L</small><b className={pnlCls(pnl)}>{usd(pnl)}</b></div>
        <div><small>Trades</small><b>{trades === null ? "—" : String(trades)}</b></div>
        <div><small>Win rate</small><b>{wr === null ? "—" : `${n(wr, 1)}%`}</b></div>
        {extra.slice(0, 5).map(([k, v]) => <div key={k}><small>{label(k)}</small><b>{typeof v === "number" ? n(v) : formatLabel(v)}</b></div>)}
      </div>
      {b.regime && <div className="chips"><span className={`chip ${regimeCls(b.regime)}`}>Regime: {formatLabel(b.regime)}</span></div>}
      {b.summary && <p className="cat">{formatLabel(b.summary)}</p>}
      <List title="What worked" xs={worked} />
      <List title="What failed" xs={failed} />
      <List title="Replay" xs={b.bullets} />
      <List title="Lessons & strategy tweaks" xs={b.lessons} />
      {b.focus_symbols.length > 0 && <div className="chips">{b.focus_symbols.map((s) => <TickerLink key={s} symbol={s} className="chip tchip" />)}</div>}
      <div className="dim small">{formatLabel(b.source)} · updated {ago(b.updated_at)}</div>
    </article>
  );
}

/** Pre-Market Game Plan + Post-Close Replay with a date/history switcher. */
export function DailyBriefs({ initial }: { initial: Payload | null }) {
  const [data, setData] = useState<Payload | null>(initial);
  const [date, setDate] = useState<string | null>(null);

  useEffect(() => {
    const load = async () => {
      try { const r = await fetch("/api/briefs?limit=30", { cache: "no-store", credentials: "same-origin" }); if (r.ok) setData(await r.json()); }
      catch { /* keep last good data */ }
    };
    const t = setInterval(load, 60000);
    return () => clearInterval(t);
  }, []);

  const dates = useMemo(() => [...new Set((data?.briefs ?? []).map((b) => b.date))].sort().reverse(), [data]);
  const active = date && dates.includes(date) ? date : null;
  const pre = active ? data?.briefs.find((b) => b.date === active && b.type === "pre_market") ?? null : data?.latest_pre_market ?? null;
  const post = active ? data?.briefs.find((b) => b.date === active && b.type === "post_close") ?? null : data?.latest_post_close ?? null;

  return (
    <section className="card" id="briefs"><h2>Game Plan &amp; Replay</h2>
      {dates.length > 1 && (
        <div className="seg compact" role="tablist" aria-label="Brief date">
          <button className={!active ? "on" : ""} onClick={() => setDate(null)}>Latest</button>
          {dates.slice(0, 14).map((d) => <button key={d} className={active === d ? "on" : ""} onClick={() => setDate(d)}>{dateLabel(d)}</button>)}
        </div>)}
      <div className="briefs"><PreMarket b={pre} /><PostClose b={post} /></div>
    </section>
  );
}
