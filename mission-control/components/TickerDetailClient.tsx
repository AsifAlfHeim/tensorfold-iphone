"use client";
import {CatalystCalendar} from "./CatalystCalendar";
import { formatLabel, metric, confidenceText } from "./format";
import { InfoPopover, PlaybookGuideModal } from "./PlaybookGuide";
import { indicatorId, strategyTopic } from "./playbookData";
import Link from "next/link";
import { useEffect, useState } from "react";
import type { TickerDetail } from "@/lib/tickerDetail";
import { MarketChart } from "./MarketChart";
import { HouseMoneyTracker, houseMoneyEligible } from "./HouseMoneyTracker";
import { OptionsPayoffVisualizer } from "./OptionsPayoffVisualizer";
import { ConfluenceBadge } from "./ConfluenceBadge";
import { OptionsChainSandbox } from "./OptionsChainSandbox";
import { useTradeMarkers } from "./tradeMarkers";
import { ago, n, pct, pnlCls, usd, type Row } from "./format";

const vol = (v: unknown) => (!(Number(v)>0) || !Number.isFinite(Number(v)) ? "—"
  : Number(v) >= 1e9 ? `${(Number(v) / 1e9).toFixed(2)}B` : Number(v) >= 1e6 ? `${(Number(v) / 1e6).toFixed(2)}M`
  : Number(v) >= 1e3 ? `${(Number(v) / 1e3).toFixed(1)}K` : formatLabel(v));
const levels = (xs: number[] | undefined) => (xs && xs.length ? xs.map((x) => n(x)).join(", ") : "—");

/** Robinhood / Fidelity-style drill-down for one ticker. Polls /api/ticker/[symbol]; shows only recorded data. */
export function TickerDetailClient({ initial }: { initial: TickerDetail }) {
  const [d, setD] = useState<TickerDetail>(initial);
  const [inList, setInList] = useState(initial.in_watchlist);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const sym = d.symbol;
  const markers = useTradeMarkers(sym);
  const [vix, setVix] = useState<number | null>(null);
  useEffect(() => {
    fetch("/api/market", { cache: "no-store", credentials: "same-origin" }).then((r) => (r.ok ? r.json() : null)).then((j) => {
      const v = Array.isArray(j?.snapshots) ? j.snapshots.find((m: Row) => /VIX/i.test(String(m.symbol))) : null;
      if (v?.price != null) setVix(Number(v.price));
    }).catch(() => undefined);
  }, []);

  useEffect(() => {
    let live = true;
    const load = async () => {
      try {
        const res = await fetch(`/api/ticker/${encodeURIComponent(sym)}`, { cache: "no-store", credentials: "same-origin" });
        if (res.ok && live) { const j = await res.json(); setD(j); setInList(j.in_watchlist); }
      } catch { /* keep last good data */ }
    };
    const t = setInterval(load, 30000);
    return () => { live = false; clearInterval(t); };
  }, [sym]);

  async function toggle() {
    setBusy(true); setErr(null);
    const method = inList ? "DELETE" : "POST";
    try {
      const res = await fetch(method === "DELETE" ? `/api/watchlist?symbol=${encodeURIComponent(sym)}` : "/api/watchlist", {
        method, headers: { "content-type": "application/json" }, credentials: "same-origin",
        body: method === "POST" ? JSON.stringify({ symbol: sym, added_by: "dashboard" }) : undefined,
      });
      const j = await res.json().catch(() => ({}));
      if (!res.ok) { setErr(j.error ?? `Request failed (${res.status})`); return; }
      setInList(!inList);
    } catch { setErr("Network error"); } finally { setBusy(false); }
  }

  const s = d.snapshot;
  const [lastBar,setLastBar]=useState<{close:number;ts:string}|null>(null);
  const options = d.positions.filter((p) => p.is_option);
  const stats: [string, React.ReactNode][] = s ? [
    ["Open", n(s.open)], ["Prev Close", n(s.prev_close)], ["Day High", n(s.day_high)], ["Day Low", n(s.day_low)],
    ["Volume", vol(s.volume)], ["RVOL", metric(s.rvol,2,"x")], ["ATR", metric(s.atr)], ["RSI-14", metric(s.rsi_14, 1)],
    ["MACD", s.macd === null ? "—" : <>{n(s.macd)} / {n(s.macd_signal)} / <span className={pnlCls(s.macd_hist)}>{n(s.macd_hist)}</span></>],
    ["Trend Strength", s.trend_strength === null ? "—" : `${n(s.trend_strength, 0)}/100`],
    ["VWAP", metric(s.vwap)], ["EMA 9 / 20", `${metric(s.ema9)} / ${metric(s.ema20)}`], ["ORB H / L", `${metric(s.orb_high)} / ${metric(s.orb_low)}`],
    ["Support", <span key="s" className="up">{levels(s.support)}</span>], ["Resistance", <span key="r" className="down">{levels(s.resistance)}</span>],
  ] : [];

  return (
    <main>
      <nav className="row"><Link href="/#market" className="back">← Market</Link><Link href="/ticker/SPY">SPY</Link><Link href="/ticker/QQQ">QQQ</Link><PlaybookGuideModal/></nav>
      <section className="card tk-hd">
        <div className="row" style={{ flexWrap: "wrap" }}>
          <div>
            <div style={{ display: "flex", alignItems: "center", gap: 8 }}><h1 className="tk-sym">{sym}</h1>
              {s && <ConfluenceBadge input={{ price: s.price, vwap: s.vwap, orbHigh: s.orb_high, orbLow: s.orb_low, ema9: s.ema9, ema20: s.ema20, rvol: s.rvol, vix,
                newsScore: d.news.find((x) => x.impact_score !== null)?.impact_score ?? null }} />}</div>
            {s && Number(s.price)>0 ? (<div className="tk-px"><span className="px">{n(s.price)}</span>
              <span className={`chgpill ${pnlCls(s.day_change_pct) || "flat"}`}>{s.day_change === null || Number(s.prev_close)<=0 ? "—" : `${s.day_change > 0 ? "+" : ""}${n(s.day_change)}`} {Number(s.prev_close)>0?`(${pct(s.day_change_pct)})`:""}</span></div>)
              : lastBar?<div className="tk-px"><b className="px">{metric(lastBar.close)}</b><small>Last close · {new Date(lastBar.ts).toLocaleString("en-US",{timeZone:"America/New_York"})} ET</small></div>: <div className="dim small">No {sym} snapshot yet. Live price appears after the watcher&apos;s next quote.</div>}
            {s && <div className="dim small">{s.regime ? `${formatLabel(s.regime)} · ` : ""}Updated {ago(s.quote_as_of)}</div>}
          </div>
          {d.is_core ? <span className="chip ok core-badge" title="Core symbols are always watched">Core</span> : (
            <button className={`wl-btn ${inList ? "on" : ""}`} disabled={busy} onClick={() => void toggle()}>
              {inList ? "✓ On Watchlist · Remove" : "+ Add to Watchlist"}</button>)}
        </div>
        {err && <div className="down small" role="alert">{err}</div>}
      </section>

      <section className="card"><h2>Chart</h2><MarketChart key={sym} symbol={sym} onLatest={setLastBar} tradeMarkers={markers} /></section>
      <section className="card"><OptionsChainSandbox symbol={sym} /></section>

      <section className="card"><CatalystCalendar symbol={sym} limit={4}/></section>
      <section className="card"><h2>Day Stats</h2>
        {!s ? <div className="banner">No market snapshot recorded for {sym} yet.</div>
          : <div className="statgrid"><div><small>VIX <InfoPopover topicId="vix"/></small><b>{metric(vix)}</b></div>{stats.map(([k, v]) => <div key={k}><small>{k}{indicatorId(k)&&<InfoPopover topicId={indicatorId(k)}/>}</small><b>{v}</b></div>)}</div>}
      </section>

      <section className="card"><h2>Open Positions on {sym}</h2>
        {!d.positions.length ? <div className="banner">No open positions on {sym}.</div> : (
          <div className="focus">{d.positions.map((p: Row, i) => (
            <article className="pc" key={`${p.symbol}:${p.strategy ?? ""}:${i}`}>
              <div className="row"><b className="sym">{formatLabel(p.strategy ?? p.symbol)}<InfoPopover topicId={strategyTopic(p.strategy)}/></b>
                <span className="chips"><span className="chip">{p.is_option ? (p.instrument_type === "multi_leg_option" ? "Multi-leg" : "Option") : "Equity"}</span>
                  {p.side && <span className="chip">{formatLabel(p.side)}</span>}{p.dte !== null && p.dte !== undefined && <span className="chip warn">{p.dte} DTE</span>}</span></div>
              <div className="kv">
                <span>Qty</span><b>{n(p.qty, 0)}</b>
                <span>Entry</span><b>{n(p.entry_price)}</b>
                <span>Current</span><b>{n(p.current_price)}</b>
                {p.net_debit_credit !== null && p.net_debit_credit !== undefined && (<><span>Net {formatLabel(p.net_type??"")}</span><b>{n(p.net_debit_credit)}</b></>)}
                <span>Target / Stop</span><b>{n(p.target_price)} / {n(p.stop_price)}</b>
                <span>Unrealized</span><b className={pnlCls(p.unrealized_pnl)}>{usd(p.unrealized_pnl)} {p.unrealized_pnl_pct === null ? "" : `(${pct(p.unrealized_pnl_pct)})`}</b>
              </div>
              {houseMoneyEligible(p) && <HouseMoneyTracker compact qty={Number(p.qty)} avgEntry={p.entry_price == null ? null : Number(p.entry_price)} mark={p.current_price == null ? null : Number(p.current_price)}
                isOption={!!p.is_option} scaledOut={!!p.scaled_out} costRecovered={p.initial_cost_recovered===true} contractsTrimmed={p.contracts_trimmed ?? null} />}
              {Array.isArray(p.legs) && p.legs.length > 0 && <div className="dim small">{p.legs.length} leg{p.legs.length > 1 ? "s" : ""} · {p.source === "monitor" ? "Position monitor" : "Brokerage Manager"}</div>}
            </article>))}</div>)}
      </section>
      {<OptionsPayoffVisualizer symbol={sym} initialPositions={options.filter((p) => p.source === "monitor")}
        initialOpenPositions={options.filter((p) => p.source === "brokerage")} initialMarket={s?.price||lastBar?[{symbol:sym,price:s?.price||lastBar?.close}]:[]} />}

      <section className="card"><h2>News &amp; DeepSeek Predicted Impact</h2>
        {!d.news.length ? <div className="banner">No linked headlines for {sym} yet.</div> : d.news.map((x) => (
          <div className="pk" key={x.id ?? x.title}><span>{x.url ? <a href={x.url} target="_blank" rel="noreferrer">{x.title}</a> : x.title}
            <small>{formatLabel(x.source)} · {ago(x.published_at)}{x.predicted_impact?.scored_by ? ` · ${formatLabel(x.predicted_impact.scored_by)}` : ""}</small>
            {x.predicted_impact?.rationale && <small>{formatLabel(x.predicted_impact.rationale)}</small>}</span>
            <span className="chips" style={{ flexShrink: 0 }}>
              {x.sentiment && <span className={`chip dir-${x.sentiment}`}>{formatLabel(x.sentiment)} {n(x.impact_score)}</span>}
              {x.predicted_impact?.move_pct !== null && x.predicted_impact?.move_pct !== undefined && <span className={`chip ${pnlCls(x.predicted_impact.move_pct) === "up" ? "ok" : "warn"}`}>move {pct(x.predicted_impact.move_pct, 1)}</span>}
              {x.predicted_impact?.confidence !== null && x.predicted_impact?.confidence !== undefined && <span className="chip dim">conf {confidenceText(x.predicted_impact.confidence)}</span>}
            </span></div>))}
      </section>

      <section className="card"><h2>Shadow Strategies on {sym}</h2>
        {!d.shadow.strategies.length ? <div className="banner">No shadow trades recorded on {sym}.</div> : (<>
          <div className="statstrip sub">
            <div><small>Trades</small><b>{d.shadow.total_trades}</b></div>
            <div><small>Total P&amp;L</small><b className={pnlCls(d.shadow.total_pnl)}>{usd(d.shadow.total_pnl)}</b></div>
            <div><small>Win rate</small><b>{d.shadow.win_rate === null ? "—" : `${n(d.shadow.win_rate, 1)}%`}</b></div>
          </div>
          <table><thead><tr><th>Strategy</th><th>Trades</th><th>W / L</th><th>Win %</th><th>P&amp;L</th><th>Avg</th><th>PF</th><th>Status</th></tr></thead>
            <tbody>{d.shadow.strategies.map((r) => (<tr key={r.id}><td>{formatLabel(r.strategy)}<InfoPopover topicId={strategyTopic(r.strategy)}/></td><td>{r.trades}</td><td>{r.wins} / {r.losses}</td>
              <td>{r.win_rate === null ? "—" : `${n(r.win_rate, 1)}%`}</td><td className={pnlCls(r.total_pnl)}>{usd(r.total_pnl)}</td>
              <td>{usd(r.avg_pnl)}</td><td>{n(r.profit_factor)}</td><td><span className="chip dim">{formatLabel(r.status)}</span></td></tr>))}</tbody></table>
        </>)}
      </section>
    </main>
  );
}
