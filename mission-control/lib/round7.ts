import { flatClock, etClock } from "./marketCalendar";
/** Round 7 client-safe helpers: ET hard-close countdown, tick freshness, ⌘K search, trade-event diffing. No DB imports. */

export type Countdown = { phase: string; seconds: number | null; text: string; cutoff: string; etTime: string };
/** "h:mm:ss AM/PM ET" wall clock in America/New_York. */
export const etTimeLabel = (now: Date) => now.toLocaleTimeString("en-US", { timeZone: "America/New_York", hour: "numeric", minute: "2-digit", second: "2-digit" }) + " ET";
/** Live countdown to the 3:20 PM ET hard-flat (12:20 PM on early-close days). */
export function hardCloseCountdown(now: Date): Countdown {
  const c = flatClock(now);
  const base = { phase: c.phase, seconds: c.seconds, cutoff: c.cutoff, etTime: etTimeLabel(now) };
  if (c.seconds == null) return { ...base, text: c.phase === "premarket" ? `Opens 9:30 AM ET` : c.phase === "weekend" ? "Weekend" : c.phase === "holiday" ? "Holiday" : "Closed" };
  if (c.seconds === 0) return { ...base, text: "Be flat" };
  const s = c.seconds;
  return { ...base, text: `${Math.floor(s / 3600)}:${String(Math.floor(s / 60) % 60).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}` };
}
export const etSecs = (now: Date) => etClock(now).secs;

const SESSION_LABEL: Record<string, string> = { regular: "LIVE", pre: "EXTENDED", post: "EXTENDED", overnight: "OVERNIGHT", closed: "CLOSED" };
/** Compact age: 4s, 2m, 1h. */
export function ageShort(ms: number) {
  const s = Math.max(0, Math.round(ms / 1000));
  return s < 60 ? `${s}s` : s < 3600 ? `${Math.floor(s / 60)}m` : `${Math.floor(s / 3600)}h`;
}
/** "● LIVE · 4s ago" / "EXTENDED · 12s ago" / "OVERNIGHT · 1m ago" / "CLOSED". */
export function freshnessLabel(session: string | null | undefined, lastTickAt: string | number | Date | null | undefined, now = Date.now()) {
  const label = SESSION_LABEL[session ?? "closed"] ?? "CLOSED";
  if (label === "CLOSED") return "CLOSED";
  const t = lastTickAt == null ? NaN : new Date(lastTickAt).getTime();
  const head = label === "LIVE" ? "● LIVE" : label;
  return Number.isFinite(t) ? `${head} · ${ageShort(now - t)} ago` : head;
}

export const POPULAR_SYMBOLS = ["SPY", "QQQ", "VIX", "IWM", "NVDA", "TSLA", "AMD", "PLTR", "AAPL", "MSFT", "META", "AMZN", "GOOGL", "NFLX", "COIN", "BTC-USD", "ETH-USD", "TLT", "GLD", "XLF", "SMH"] as const;
export type SearchResult = { symbol: string; base: string; kind: "watch" | "history" | "popular" | "typed" | "option"; label: string };
const TICKER = /^\^?[A-Z][A-Z0-9.\-]{0,9}$/;
/** Option contracts typed like "SPY 600C 2026-12-31", "SPY261231C00600000" -> underlying. */
export function baseSymbol(raw: string): string {
  const s = raw.trim().toUpperCase();
  const occ = /^([A-Z]{1,6})\d{6}[CP]\d{8}$/.exec(s.replace(/\s+/g, ""));
  if (occ) return occ[1];
  return s.split(/[\s:]+/)[0] ?? s;
}
export const isOptionText = (raw: string) => { const s = raw.trim().toUpperCase(); return /^[A-Z]{1,6}\d{6}[CP]\d{8}$/.test(s.replace(/\s+/g, "")) || /\s\d+(\.\d+)?\s?[CP]\b/.test(s); };

/** Ranked autocomplete: exact > prefix > substring; watched before history before popular. Arbitrary typed tickers/contracts are offered first when not already listed. */
export function searchSymbols(query: string, sources: { watched?: string[]; history?: string[] } = {}, limit = 12): SearchResult[] {
  const q = query.trim().toUpperCase();
  const pools: [SearchResult["kind"], string[]][] = [["watch", sources.watched ?? []], ["history", sources.history ?? []], ["popular", [...POPULAR_SYMBOLS]]];
  const seen = new Set<string>(), scored: [number, SearchResult][] = [];
  pools.forEach(([kind, xs], pi) => {
    for (const raw of xs) {
      const sym = baseSymbol(String(raw)); if (!sym || seen.has(sym)) continue;
      const hay = sym.replace(/^\^/, "");
      const rank = !q ? 2 : hay === q || sym === q ? 0 : hay.startsWith(q) ? 1 : hay.includes(q) ? 2 : -1;
      if (rank < 0) continue;
      seen.add(sym);
      scored.push([rank * 10 + pi, { symbol: sym, base: sym, kind, label: kind === "watch" ? "Watchlist" : kind === "history" ? "Recent" : "Popular" }]);
    }
  });
  const out = scored.sort((a, b) => a[0] - b[0]).map((x) => x[1]);
  if (q && isOptionText(q)) out.unshift({ symbol: q, base: baseSymbol(q), kind: "option", label: "Option contract" });
  else if (q && TICKER.test(q) && !seen.has(q)) {
    const typed: SearchResult = { symbol: q, base: q, kind: "typed", label: "Ticker" };
    // Prefix matches ("BTC" -> BTC-USD, "N" -> NVDA) stay first; the raw typed ticker follows them.
    const prefixed = out.filter((r) => r.symbol.replace(/^\^/, "").startsWith(q)).length;
    out.splice(prefixed, 0, typed);
  }
  return out.slice(0, limit);
}

export type ChimeKind = "open" | "trim" | "close";
type TradeLike = { id?: unknown; closed_at?: unknown; notes?: unknown; outcome?: unknown; exit_price?: unknown; qty?: unknown; updated_at?: unknown };
/** Stable per-trade state used for diffing refreshes. */
export function tradeState(t: TradeLike): string {
  const scale = /scale|trim|house/i.test(String(t.notes ?? "")) && t.exit_price != null && t.exit_price !== "";
  return t.closed_at ? "closed" : scale ? `trim:${String(t.qty ?? "")}:${String(t.exit_price)}` : "open";
}
/** New open/trim/close events between two trade snapshots. First load (prev = null) never chimes. */
export function diffTradeEvents(prev: TradeLike[] | null, next: TradeLike[]): { id: string; kind: ChimeKind }[] {
  if (!prev) return [];
  const before = new Map(prev.map((t) => [String(t.id), tradeState(t)]));
  const out: { id: string; kind: ChimeKind }[] = [];
  for (const t of next) {
    const id = String(t.id), was = before.get(id), now = tradeState(t);
    if (was === now) continue;
    if (now === "closed") out.push({ id, kind: "close" });
    else if (now.startsWith("trim")) out.push({ id, kind: "trim" });
    else if (was === undefined) out.push({ id, kind: "open" });
  }
  return out;
}
