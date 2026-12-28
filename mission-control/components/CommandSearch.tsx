"use client";
import { useEffect, useMemo, useRef, useState } from "react";
import { baseSymbol, searchSymbols, type SearchResult } from "@/lib/round7";
import { blackScholes, DEFAULT_IV } from "@/lib/optionsPayoff";
import { previewInPayoff } from "./OptionsChainSandbox";

export const MARKET_SYMBOL_EVENT = "alena:market-symbol";
export const WATCHLIST_EVENT = "alena:watchlist";
/** Selects `symbol` in the Market tab chart (MarketView / Ambient listen) and jumps there. */
export function jumpToChart(symbol: string) {
  window.dispatchEvent(new CustomEvent(MARKET_SYMBOL_EVENT, { detail: { symbol } }));
  goTo("market");
}
/** Sets the hash and re-fires navigation even when it is already current, so the workspace tab switches. */
export function goTo(id: string) {
  if (location.hash === "#" + id) window.dispatchEvent(new HashChangeEvent("hashchange")); else location.hash = id;
}
/** Pins to the watchlist; broadcasts the new list so every view updates. */
export async function pinToWatchlist(symbol: string): Promise<string | null> {
  try {
    const res = await fetch("/api/watchlist", { method: "POST", headers: { "content-type": "application/json" }, credentials: "same-origin", body: JSON.stringify({ symbol, added_by: "dashboard" }) });
    const j = await res.json().catch(() => ({}));
    if (!res.ok) return j.error ?? `Could not pin ${symbol}`;
    if (Array.isArray(j.symbols)) window.dispatchEvent(new CustomEvent(WATCHLIST_EVENT, { detail: { symbols: j.symbols } }));
    return null;
  } catch { return "Network error"; }
}
/** Opens Payoff Lab with an ATM 7-DTE long call on the symbol, priced from the live quote. */
export async function previewSymbolInPayoff(symbol: string): Promise<string | null> {
  const j = await fetch(`/api/ticker/${encodeURIComponent(symbol)}`, { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)).catch(() => null);
  const spot = Number(j?.quote?.price ?? j?.snapshot?.price ?? j?.last_close?.price);
  if (!(spot > 0)) return `No live price for ${symbol}`;
  const step = spot >= 200 ? 5 : spot >= 50 ? 1 : 0.5, K = Math.round(spot / step) * step, dte = 7;
  const px = Math.round(blackScholes("call", spot, K, dte / 365, DEFAULT_IV) * 100) / 100;
  goTo("payoff");
  requestAnimationFrame(() => previewInPayoff({ underlying: symbol, title: `${symbol} ${K}C · ${dte} DTE preview`, legs: [{ strike: K, option_type: "call", side: "buy", qty: 1, entry_price: px, dte }], dte, iv: DEFAULT_IV, spot, source: "search" }));
  return null;
}

/** ⌘K / Ctrl+K instant symbol search with one-tap Chart / Pin / Payoff actions. */
export function CommandSearch({ open, onClose, watched }: { open: boolean; onClose: () => void; watched: string[] }) {
  const dlg = useRef<HTMLDialogElement>(null), input = useRef<HTMLInputElement>(null);
  const [q, setQ] = useState(""), [history, setHistory] = useState<string[]>([]), [msg, setMsg] = useState<string | null>(null), [active, setActive] = useState(0);
  const [pinned, setPinned] = useState<string[]>([]);
  useEffect(() => {
    const d = dlg.current; if (!d) return;
    if (open && !d.open) { d.showModal(); setQ(""); setMsg(null); setActive(0); requestAnimationFrame(() => input.current?.focus());
      fetch("/api/history?limit=100", { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)).then((j) => {
        const items = Array.isArray(j?.items) ? j.items : Array.isArray(j?.entries) ? j.entries : [];
        setHistory([...new Set<string>(items.map((r: Record<string, unknown>) => baseSymbol(String(r.underlying ?? r.symbol ?? ""))).filter(Boolean))]);
      }).catch(() => {}); }
    if (!open && d.open) d.close();
  }, [open]);
  const all = useMemo(() => [...new Set([...watched, ...pinned])], [watched, pinned]);
  const results = useMemo(() => searchSymbols(q, { watched: all, history }), [q, all, history]);
  const run = async (fn: () => Promise<string | null> | void, close = true) => { setMsg(null); const e = await fn(); if (e) setMsg(e); else if (close) onClose(); };
  const pin = (r: SearchResult) => run(async () => { const e = await pinToWatchlist(r.base); if (!e) { setPinned((p) => [...p, r.base]); setMsg(`Pinned ${r.base}`); } return e; }, false);
  const actions = (r: SearchResult) => <span className="cs-actions">
    <button type="button" onClick={() => run(() => jumpToChart(r.base))}>Jump to Chart</button>
    <button type="button" disabled={all.includes(r.base)} onClick={() => void pin(r)}>{all.includes(r.base) ? "Pinned" : "Pin to Watchlist"}</button>
    <button type="button" onClick={() => run(() => previewSymbolInPayoff(r.base))}>Preview in Payoff Lab</button></span>;
  return <dialog className="playbook cmdk" ref={dlg} aria-label="Symbol search" onClose={onClose} onCancel={(e) => { e.preventDefault(); onClose(); }}
    onClick={(e) => { if (e.target === dlg.current) onClose(); }}>
    <div className="guide-body">
      <input ref={input} className="cs-input" aria-label="Search symbols" placeholder="Search tickers, ETFs, crypto or contracts (NVDA, BTC-USD, SPY 600C)" value={q}
        onChange={(e) => { setQ(e.target.value.toUpperCase()); setActive(0); }}
        onKeyDown={(e) => {
          if (e.key === "Escape") { e.preventDefault(); onClose(); }
          else if (e.key === "ArrowDown") { e.preventDefault(); setActive((i) => Math.min(results.length - 1, i + 1)); }
          else if (e.key === "ArrowUp") { e.preventDefault(); setActive((i) => Math.max(0, i - 1)); }
          else if (e.key === "Enter" && results[active]) { e.preventDefault(); void run(() => jumpToChart(results[active].base)); }
        }} />
      {msg && <div className="small dim" role="status">{msg}</div>}
      <ul className="cs-list" role="listbox">{results.map((r, i) => <li key={r.kind + r.symbol} className={`cs-row ${i === active ? "on" : ""}`} role="option" aria-selected={i === active} onMouseEnter={() => setActive(i)}>
        <span className="cs-sym"><b>{r.symbol}</b><small className="chip dim">{r.label}</small>{r.base !== r.symbol && <small className="dim">→ {r.base}</small>}</span>{actions(r)}</li>)}
        {!results.length && <li className="banner">No matches. Type any ticker like PLTR or BRK.B.</li>}</ul>
      <div className="small dim">↑↓ to move · Enter opens chart · Esc closes</div>
    </div>
  </dialog>;
}
