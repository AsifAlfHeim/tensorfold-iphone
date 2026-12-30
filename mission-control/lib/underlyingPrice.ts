import { quoteTime } from "./marketCalendar";
import { sql } from "./db";
import { num } from "./http";
import { fetchLiveQuote } from "./marketBars";
import { isOptionPosition, underlyingOf } from "./options";

type Row = Record<string, unknown>;
export type LastClose = { price: number; at: string | null };
export type UnderlyingQuote = { symbol: string; price: number; source: "snapshot" | "yahoo" | "last_close"; at: string | null; live: boolean };

/** Latest stored bar close per symbol (any timeframe). Empty on failure. */
export async function lastCloses(symbols: string[]): Promise<Map<string, LastClose>> {
  const out = new Map<string, LastClose>();
  if (!symbols.length) return out;
  try {
    const rows = ((await sql()`SELECT DISTINCT ON (symbol) symbol, close, ts FROM market_bars WHERE symbol = ANY(${symbols}::text[]) ORDER BY symbol, ts DESC`) ?? []) as Row[];
    for (const r of rows) {
      const price = num(r.close), at = new Date(r.ts as string);
      if (price !== null && price > 0 && r.symbol) out.set(String(r.symbol).toUpperCase(), { price, at: Number.isFinite(at.getTime()) ? at.toISOString() : null });
    }
  } catch (e) { console.error("[last-close]", e instanceof Error ? e.message : "query failed"); }
  return out;
}

/** A stored snapshot older than this is not treated as a live spot price. */
export const SNAPSHOT_FRESH_MS = 15 * 60 * 1000;
const QUOTE_TTL_MS = 20 * 1000;
const liveCache = new Map<string, { at: number; q: UnderlyingQuote | null }>();

async function yahooQuote(symbol: string, fetcher: typeof fetch, now: number): Promise<UnderlyingQuote | null> {
  const hit = liveCache.get(symbol);
  if (hit && now >= hit.at && now - hit.at < QUOTE_TTL_MS) {
    const time = quoteTime(hit.q?.at, now);
    return hit.q && { ...hit.q, live: time !== null && now - time <= SNAPSHOT_FRESH_MS };
  }
  let q: UnderlyingQuote | null = null;
  try {
    const live = await Promise.race([fetchLiveQuote(symbol, fetcher), new Promise<null>((res) => setTimeout(() => res(null), 4000))]);
    const time = quoteTime(live?.quote_as_of, now);
    if (live?.price && live.price > 0) q = { symbol, price: live.price, source: "yahoo",
      at: time === null ? null : new Date(time).toISOString(), live: time !== null && now - time <= SNAPSHOT_FRESH_MS };
  } catch { q = null; }
  liveCache.set(symbol, { at: now, q });
  return q;
}

const underlyingSymbol = (p: Row) => {
  const u = underlyingOf(p as Record<string, any>);
  return /^[A-Z][A-Z0-9.\-^]{0,11}$/.test(u) ? u : "";
};

/**
 * Spot quote for every open position's underlying (SOXL, SPY, ...), including tickers outside the watchlist.
 * Order: fresh market snapshot -> live Yahoo quote -> stale snapshot -> last stored bar close.
 */
export async function underlyingQuotes(positions: Row[], opts: { fetcher?: typeof fetch; now?: number; extra?: Row[] } = {}): Promise<Record<string, UnderlyingQuote>> {
  const fetcher = opts.fetcher ?? fetch, now = opts.now ?? Date.now();
  const syms = [...new Set([...positions, ...(opts.extra ?? [])].filter((p) => !p.status || p.status === "open").map(underlyingSymbol))].filter(Boolean);
  const out: Record<string, UnderlyingQuote> = {};
  if (!syms.length) return out;
  const snaps = new Map<string, { price: number; at: number | null }>();
  try {
    for (const r of ((await sql()`SELECT symbol, price, quote_as_of FROM market_snapshots WHERE UPPER(symbol) = ANY(${syms}::text[])`) ?? []) as Row[]) {
      const p = num(r.price), t = quoteTime(r.quote_as_of, now);
      if (p !== null && p > 0 && r.symbol) snaps.set(String(r.symbol).toUpperCase(), { price: p, at: t });
    }
  } catch (e) { console.error("[underlying-price]", e instanceof Error ? e.message : "query failed"); }
  const needLive: string[] = [];
  for (const s of syms) {
    const sn = snaps.get(s);
    if (sn && sn.at !== null && now - sn.at <= SNAPSHOT_FRESH_MS) out[s] = { symbol: s, price: sn.price, source: "snapshot", at: new Date(sn.at).toISOString(), live: true };
    else needLive.push(s);
  }
  await Promise.all(needLive.map(async (s) => {
    const q = await yahooQuote(s, fetcher, now);
    const at = snaps.get(s)?.at;
    if (q && (at == null || (quoteTime(q.at, now) ?? 0) >= at)) out[s] = q;
  }));
  const missing = syms.filter((s) => !out[s]);
  const last = missing.length ? await lastCloses(missing.filter((s) => !snaps.has(s))) : new Map<string, LastClose>();
  for (const s of missing) {
    const sn = snaps.get(s), bar = last.get(s);
    if (sn) out[s] = { symbol: s, price: sn.price, source: "snapshot", at: sn.at !== null ? new Date(sn.at).toISOString() : null, live: false };
    else if (bar) out[s] = { symbol: s, price: bar.price, source: "last_close", at: bar.at, live: false };
  }
  return out;
}

/** Adds `underlying_price` + source to rows (fresh snapshot, else live Yahoo, else last close) so Greeks work for any ticker. */
export async function withUnderlyingPrices<T extends Row>(positions: T[], opts: { fetcher?: typeof fetch; now?: number } = {}): Promise<T[]> {
  if (!positions.length) return positions;
  const quotes = await underlyingQuotes(positions, opts);
  return positions.map((p) => {
    const q = quotes[underlyingSymbol(p)];
    if (!q) return isOptionPosition(p as Record<string, any>) ? { ...p, underlying_price: null, underlying_price_source: null, underlying_price_at: null } : p;
    return { ...p, underlying_price: q.price, underlying_price_source: q.source, underlying_price_at: q.at };
  });
}

/** Positions with underlying prices plus the `underlying_quotes` map for the response. */
export async function withUnderlyingQuotes<T extends Row>(positions: T[], opts: { fetcher?: typeof fetch; now?: number; extra?: Row[] } = {}) {
  const quotes = positions.length || opts.extra?.length ? await underlyingQuotes(positions, opts) : {};
  const rows = positions.map((p) => {
    const q = quotes[underlyingSymbol(p)];
    if (!q) return isOptionPosition(p as Record<string, any>) ? { ...p, underlying_price: null, underlying_price_source: null, underlying_price_at: null } : p;
    return { ...p, underlying_price: q.price, underlying_price_source: q.source, underlying_price_at: q.at };
  });
  return { positions: rows, underlying_quotes: quotes };
}
