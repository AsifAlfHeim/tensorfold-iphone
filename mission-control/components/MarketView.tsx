"use client";
import { optionsHeading } from "@/lib/round10";
import { formatLabel, metric } from "./format";
import { InfoPopover } from "./PlaybookGuide";
import { useEffect, useState } from "react";
import { MARKET_SYMBOL_EVENT, WATCHLIST_EVENT } from "./CommandSearch";
import { activeUiOptions as activeOptionStrategies } from "./positionDisplay";
import { underlyingOf } from "@/lib/options";
import { CORE_SYMBOLS, isCoreSymbol, normalizeTicker, watchlistSymbols } from "@/lib/watchlist";
import { OptionStrategies } from "./OptionStrategies";
import { TickerLink } from "./TickerLink";
import { MarketChart } from "./MarketChart";
import { MultiChartSplitView, expectedMoveFor } from "./MultiChartSplitView";
import { MarketInternalsStrip } from "./MarketInternalsStrip";
import { CatalystCalendar } from "./CatalystCalendar";
import { ConfluenceBadge } from "./ConfluenceBadge";
import { confluenceInputFrom } from "./confluenceInput";
import { OptionsChainSandbox } from "./OptionsChainSandbox";
import { useTradeMarkers } from "./tradeMarkers";
import { ago, isVix, n, pnlCls, type Row } from "./format";

const vol = (v: unknown) => (!(Number(v)>0) || !Number.isFinite(Number(v)) ? "—"
  : Number(v) >= 1e9 ? `${(Number(v) / 1e9).toFixed(2)}B` : Number(v) >= 1e6 ? `${(Number(v) / 1e6).toFixed(2)}M`
  : Number(v) >= 1e3 ? `${(Number(v) / 1e3).toFixed(1)}K` : formatLabel(v));
const obj = (v: unknown): Row | null => (typeof v === "string" ? (() => { try { return JSON.parse(v); } catch { return null; } })() : v && typeof v === "object" ? (v as Row) : null);
const levels = (xs: unknown) => (Array.isArray(xs) && xs.length ? xs.map((x) => n(x)).join(", ") : "—");

export function MarketView({ rows, watchlist = [...CORE_SYMBOLS], positions = [], openPositions = [] }:
  { rows: Row[]; watchlist?: string[]; positions?: Row[]; openPositions?: Row[] }) {
  const [list, setList] = useState<string[]>(watchlistSymbols([...watchlist, ...rows.map((r) => String(r.symbol))].map((symbol) => ({ symbol }))));
  const [sel, setSel] = useState<string>("SPY");
  const [input, setInput] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    const pick = (e: Event) => { const s = normalizeTicker((e as CustomEvent<{ symbol?: string }>).detail?.symbol); if (!s) return; setList((l) => (l.includes(s) ? l : [...l, s])); setSel(s); };
    const wl = (e: Event) => { const s = (e as CustomEvent<{ symbols?: string[] }>).detail?.symbols; if (Array.isArray(s)) setList((l) => [...new Set([...s, ...l.filter((x) => x === sel)])]); };
    window.addEventListener(MARKET_SYMBOL_EVENT, pick); window.addEventListener(WATCHLIST_EVENT, wl);
    return () => { window.removeEventListener(MARKET_SYMBOL_EVENT, pick); window.removeEventListener(WATCHLIST_EVENT, wl); };
  }, [sel]);
  const m = rows.find((r) => String(r.symbol).toUpperCase() === sel);
  const macd = obj(m?.macd);
  const kl = obj(m?.key_levels);
  const opts = activeOptionStrategies(positions, openPositions);
  const forSel = opts.filter((p) => underlyingOf(p) === sel);
  const markers = useTradeMarkers(sel);
  const vixRow = rows.find((r) => isVix(r));
  const vix = vixRow?.price == null ? null : Number(vixRow.price);

  async function call(method: "POST" | "DELETE", symbol: string) {
    setBusy(true); setErr(null);
    try {
      const res = await fetch(method === "DELETE" ? `/api/watchlist?symbol=${encodeURIComponent(symbol)}` : "/api/watchlist", {
        method, headers: { "content-type": "application/json" }, credentials: "same-origin",
        body: method === "POST" ? JSON.stringify({ symbol, added_by: "dashboard" }) : undefined,
      });
      const j = await res.json().catch(() => ({}));
      if (!res.ok) { setErr(j.error ?? `Request failed (${res.status})`); return; }
      if (Array.isArray(j.symbols)) setList(j.symbols);
      if (method === "POST") { setSel(symbol); setInput(""); } else if (sel === symbol) setSel("SPY");
    } catch { setErr("Network error"); } finally { setBusy(false); }
  }
  const add = (e: React.FormEvent) => {
    e.preventDefault();
    const s = normalizeTicker(input);
    if (!s) { setErr("Enter a ticker like NVDA or BRK.B"); return; }
    void call("POST", s);
  };

  return (
    <section className="card" id="market"><MarketInternalsStrip /><h2>Market</h2>
      <div className="seg">{list.map((s) => (
        <span key={s} style={{ display: "inline-flex" }}>
          <button className={s === sel ? "on" : ""} onClick={() => setSel(s)}>{formatLabel(s)}</button>{isVix({symbol:s})&&<InfoPopover topicId="vix"/>}
          {rows.some((r) => r.symbol === s) && <span style={{ display: "inline-flex", alignItems: "center", marginLeft: 2 }}><ConfluenceBadge input={confluenceInputFrom(rows.find((r) => r.symbol === s), { vix })} /></span>}
          <TickerLink symbol={s} className="chip tchip wl-info"><span aria-label={`Open ${s} info page`} title={`Open ${s} info page`}>↗</span></TickerLink>
          {!isCoreSymbol(s) && <button aria-label={`Remove ${s}`} title={`Remove ${s}`} disabled={busy} onClick={() => void call("DELETE", s)}>×</button>}
        </span>))}
        <form onSubmit={add} style={{ display: "inline-flex", gap: 4 }}>
          <input value={input} onChange={(e) => setInput(e.target.value.toUpperCase())} placeholder="Add ticker" maxLength={10} style={{ width: 100 }} aria-label="Add ticker" />
          <button type="submit" disabled={busy || !input.trim()}>Add Ticker</button>
        </form></div>
      {err && <div className="down" role="alert">{err}</div>}
      <div className="row small"><TickerLink symbol={sel}><b className="sym">{sel}</b></TickerLink>
        <span className="btns"><button type="button" className="hdr-btn" onClick={() => window.dispatchEvent(new CustomEvent("alena:ambient", { detail: { symbol: sel } }))}>Ambient</button>
        <TickerLink symbol={sel} className="tlink dim">Open {sel} info page →</TickerLink></span></div>
      <MarketChart key={sel} symbol={sel} tradeMarkers={markers} expectedMove={expectedMoveFor(sel, rows, vix)} />
      {!m ? <div className="dim small">No {sel} snapshot yet. Live indicators appear after the watcher&apos;s next quote.</div> : (
        <div className="statstrip sub">
          <div><small>VIX <InfoPopover topicId="vix"/></small><b>{metric(vix)}</b></div>
          <div><small>Volume</small><b>{vol(m.volume)}</b></div>
          <div><small>ORB H / L <InfoPopover topicId="orb"/></small><b>{metric(m.orb_high)} / {metric(m.orb_low)}</b></div>
          <div><small>EMA 9 / 20 <InfoPopover topicId="ema"/></small><b>{metric(m.ema9)} / {metric(m.ema20)}</b></div>
          <div><small>MACD <InfoPopover topicId="macd"/></small><b>{macd ? <>{n(macd.line)} / {n(macd.signal)} / <span className={pnlCls(macd.histogram)}>{n(macd.histogram)}</span></> : "—"}</b></div>
          <div><small>Trend</small><b>{m.trend_strength == null ? "—" : `${n(m.trend_strength, 0)}/100`}</b></div>
          <div><small>Support</small><b className="up">{levels(kl?.support)}</b></div>
          <div><small>Resistance</small><b className="down">{levels(kl?.resistance)}</b></div>
          <div><small>Regime</small><b>{formatLabel(m.regime)}</b></div>
          <div><small>Updated</small><b>{ago(m.quote_as_of)}</b></div>
        </div>)}
      <OptionsChainSandbox key={sel} symbol={sel} />
      <CatalystCalendar limit={8} />
      {opts.length > 0 && (<>
        <h3>{optionsHeading(sel)}</h3>
        <OptionStrategies items={forSel} empty={`No active option strategies on ${sel}.`} />
        {forSel.length < opts.length && (<><h3>{optionsHeading(null)}</h3><OptionStrategies items={opts.filter((p) => underlyingOf(p) !== sel)} /></>)}
      </>)}
    </section>
  );
}
