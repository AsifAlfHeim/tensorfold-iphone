"use client";
import { addToggleLabel, historyPriceLabel } from "@/lib/round10";
import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { CORE_SYMBOLS, isCoreSymbol, normalizeTicker, watchlistSymbols } from "@/lib/watchlist";
import { FlashValue, InlineSparkline, useSession } from "./LiveBits";
import { baseSymbol } from "@/lib/round7";
import { n, pct, pnlCls, usd, type Row } from "./format";

const FILTERS = [["all", "All"], ["viewed", "Viewed"], ["traded", "Traded"], ["options", "Options"], ["equities", "Stocks & ETFs"], ["crypto", "Crypto"]] as const;
type Filter = (typeof FILTERS)[number][0];
const num = (v: unknown) => (v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));

export function matchesHistoryFilter(r: Row, f: Filter) {
  const ac = String(r.asset_class ?? ""), ev = String(r.event_type ?? "");
  return f === "all" ? true : f === "viewed" || f === "traded" ? ev === f
    : f === "options" ? ac === "option" || ac === "multi_leg" : f === "equities" ? ac === "stock" || ac === "etf" : ac === "crypto";
}
export function etStamp(iso: unknown, now = Date.now()) {
  const t = Date.parse(String(iso ?? "")); if (!Number.isFinite(t)) return "—";
  const s = Math.max(0, Math.round((now - t) / 1000));
  if (s < 60) return "just now"; if (s < 3600) return `${Math.floor(s / 60)}m ago`; if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  return new Date(t).toLocaleString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) + " ET";
}
export function sparkPath(vals: number[], w = 96, h = 28) {
  const v = vals.filter((x) => Number.isFinite(x)); if (v.length < 2) return "";
  const lo = Math.min(...v), hi = Math.max(...v), sp = hi - lo || 1;
  return v.map((x, i) => `${i ? "L" : "M"}${((i / (v.length - 1)) * w).toFixed(1)},${(h - 2 - ((x - lo) / sp) * (h - 4)).toFixed(1)}`).join("");
}

type SparkMap = Record<string, { points: number[]; price: number | null; changePct: number | null; session: string; updatedAt: string | null }>;
/** Unique base symbols across watchlist + history (option contracts -> underlying), capped at the endpoint's 60. */
export function sparkSymbols(list: string[], hist: Row[] | null): string[] {
  const out: string[] = [];
  for (const raw of [...list, ...(hist ?? []).map((r) => String(r.underlying ?? r.symbol ?? ""))]) { const s = normalizeTicker(baseSymbol(raw)); if (s && !out.includes(s)) out.push(s); }
  return out.slice(0, 60);
}
/** One batched sparkline fetch for every row; refreshes each minute. */
function useSparklines(symbols: string[]) {
  const [map, setMap] = useState<SparkMap>({});
  const key = symbols.join(",");
  useEffect(() => {
    if (!key) return;
    let live = true;
    const load = () => fetch(`/api/market/sparklines?symbols=${encodeURIComponent(key)}`, { cache: "no-store" }).then((r) => (r.ok ? r.json() : null))
      .then((j) => { if (live && j?.sparklines) setMap((m) => ({ ...m, ...j.sparklines })); }).catch(() => {});
    void load(); const id = setInterval(() => { if (!document.hidden) void load(); }, 60_000);
    return () => { live = false; clearInterval(id); };
  }, [key]);
  return map;
}

export function WatchlistTab({ rows, watchlist = [...CORE_SYMBOLS] }: { rows: Row[]; watchlist?: string[] }) {
  const router = useRouter();
  const session = useSession();
  const closed = session === "closed" || session == null;
  const extended = session === "pre" || session === "post" || session === "overnight";
  const [list, setList] = useState<string[]>(() => watchlistSymbols([...watchlist].map((symbol) => ({ symbol }))));
  const [quotes, setQuotes] = useState<Row[]>(rows);
  const [input, setInput] = useState(""); const [err, setErr] = useState<string | null>(null); const [busy, setBusy] = useState(false);
  const [hist, setHist] = useState<Row[] | null>(null); const [filter, setFilter] = useState<Filter>("all");
  useEffect(() => setQuotes(rows), [rows]);
  const loadHist = () => fetch("/api/history?limit=100", { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)).then((j) => setHist(Array.isArray(j?.items) ? j.items : Array.isArray(j?.entries) ? j.entries : Array.isArray(j) ? j : [])).catch(() => setHist([]));
  useEffect(() => { void loadHist(); }, []);
  const q = (s: string) => quotes.find((r) => String(r.symbol).toUpperCase() === s);

  const mutate = async (method: "POST" | "DELETE", raw: string) => {
    const symbol = normalizeTicker(raw); if (!symbol) { setErr("Enter a ticker like NVDA or BRK.B"); return; }
    if (method === "DELETE" && isCoreSymbol(symbol)) return;
    setBusy(true); setErr(null);
    try {
      const res = await fetch(method === "DELETE" ? `/api/watchlist?symbol=${encodeURIComponent(symbol)}` : "/api/watchlist",
        { method, headers: { "content-type": "application/json" }, body: JSON.stringify({ symbol }) });
      const j = await res.json().catch(() => ({}));
      if (!res.ok) { setErr(j.error ?? `Could not ${method === "POST" ? "add" : "remove"} ${symbol}`); return; }
      setList(Array.isArray(j.symbols) ? j.symbols : method === "POST" ? watchlistSymbols([...list, symbol].map((s) => ({ symbol: s }))) : list.filter((s) => s !== symbol));
      if (method === "POST") setInput("");
    } catch { setErr("Network error"); } finally { setBusy(false); }
  };
  const open = (symbol: string, price?: number | null) => {
    void fetch("/api/history", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ symbol, event_type: "viewed", source: "web", ...(price ? { price } : {}) }) }).catch(() => {});
    router.push("/ticker/" + encodeURIComponent(symbol));
  };
  const shown = useMemo(() => (hist ?? []).filter((r) => matchesHistoryFilter(r, filter)), [hist, filter]);
  const symbols = useMemo(() => sparkSymbols(list, hist), [list, hist]);
  const sparks = useSparklines(symbols);
  const [adding, setAdding] = useState(false);
  const [editing, setEditing] = useState(false);
  const histBase = (r: Row) => normalizeTicker(baseSymbol(String(r.underlying ?? r.symbol ?? ""))) ?? "";
  useEffect(() => {
    const pin = (e: Event) => { const s = (e as CustomEvent<{ symbols?: string[] }>).detail?.symbols; if (Array.isArray(s)) setList(s); };
    window.addEventListener("alena:watchlist", pin); return () => window.removeEventListener("alena:watchlist", pin);
  }, []);

  return <>
    <section className="card" id="watchlist">
      <div className="hd"><h2>Watchlist</h2><span className="dim small">{list.length} symbols</span></div>
      <div className="row small"><span className="dim small">Sparklines · 1D / Today</span><button type="button" className="hdr-btn" aria-expanded={adding} onClick={() => setAdding((v) => !v)}>{addToggleLabel(adding)}</button><button type="button" className="hdr-btn" aria-pressed={editing} onClick={() => setEditing((v) => !v)}>{editing ? "Done" : "Edit"}</button></div>
      {adding && <form className="wl-add" onSubmit={(e) => { e.preventDefault(); void mutate("POST", input); }}>
        <input aria-label="Add ticker" placeholder="Add ticker (e.g. NVDA)" value={input} maxLength={10} onChange={(e) => setInput(e.target.value.toUpperCase())} />
        <button type="submit" disabled={busy || !input.trim()}>Add</button>
      </form>}
      {err && <div className="down small" role="alert">{err}</div>}
      <ul className="wl-list">{list.map((s) => {
        const r = q(s), sp = sparks[s], px = num(r?.price ?? r?.last) ?? sp?.price ?? null;
        const reg = num(r?.change_pct ?? r?.day_change_pct) ?? sp?.changePct ?? null, ext = num(r?.extended_change_pct ?? r?.ext_change_pct);
        const chg = extended && ext != null ? ext : reg;
        return <li key={s} className="wl-row">
          <button type="button" className="wl-open" onClick={() => open(s, px)} aria-label={`Open ${s}`}>
            <span className="wl-sym"><b>{s}</b>{isCoreSymbol(s) && <small className="chip dim">Core</small>}</span>
            <InlineSparkline points={sp?.points} width={96} height={28} className="wl-spark" />
            <span className="wl-px"><FlashValue value={px} closed={closed} text={px == null ? "—" : n(px)} /></span>
            <span className={`chgpill wl-row-pct ${pnlCls(chg) || "flat"}`}>{extended && ext != null ? (session === "overnight" ? "OVN " : session === "pre" ? "PRE " : "AH ") : ""}{pct(chg)}</span>
          </button>
          {editing && !isCoreSymbol(s) ? <button type="button" className="wl-rm" disabled={busy} aria-label={`Remove ${s}`} onClick={() => void mutate("DELETE", s)}>✕</button> : null}
        </li>;
      })}</ul>
    </section>
    <section className="card" id="history">
      <div className="hd"><h2>Recent History (Last 100)</h2><span className="dim small">{hist ? `${shown.length} shown` : ""}</span></div>
      <div className="seg">{FILTERS.map(([k, l]) => <button key={k} type="button" className={filter === k ? "on" : ""} aria-pressed={filter === k} onClick={() => setFilter(k)}>{l}</button>)}</div>
      {hist == null ? <div className="banner">Loading history…</div> : !shown.length ? <div className="banner">No history yet</div> :
        <ul className="hist-list">{shown.map((r, i) => {
          const legs = Array.isArray(r.legs) ? (r.legs as Row[]) : [];
          return <li key={r.id ?? `${r.symbol}-${i}`} className="hist-row">
            <button type="button" className="wl-open" onClick={() => open(histBase(r) || String(r.symbol).split(" ")[0])}>
              <span className="hist-main"><b>{String(r.symbol)}</b> <span className="dim">{r.display_label && r.display_label !== r.symbol ? String(r.display_label) : ""}</span>
                <span className="chips">
                  {r.asset_class && <span className={`chip ac-${r.asset_class}`}>{String(r.asset_class).replace("_", "-").toUpperCase()}</span>}
                  <span className={`chip ${r.event_type === "traded" ? "ok" : "acc"}`}>{r.event_type === "traded" ? "Traded" : "Viewed"}</span>
                  {legs.map((l, j) => <span key={j} className="chip leg">{[l.side ?? l.action, l.qty ?? l.quantity, l.strike, l.option_type ?? l.right, l.expiry ?? l.expiration].filter((x) => x != null && x !== "").join(" ") || "Leg"}</span>)}
                </span></span>
              <InlineSparkline points={sparks[histBase(r)]?.points} className="hist-spark" />
              <span className="hist-meta"><b><small className="dim">{historyPriceLabel(r)} </small>{num(r.price) == null ? "—" : usd(r.price)}</b><small className="dim">{etStamp(r.created_at ?? r.occurred_at ?? r.ts)}</small></span>
            </button>
          </li>;
        })}</ul>}
    </section>
  </>;
}
