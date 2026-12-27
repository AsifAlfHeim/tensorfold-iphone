import { blackScholes, bsGreeks, DEFAULT_IV, RATE } from "./optionsPayoff";
/** Round 5: live options chain from Yahoo with synthetic Black-Scholes fallback (never throws). */
export type OptionChainRow = { contract_symbol: string; strike: number; kind: "call" | "put"; expiry: string; bid: number | null; ask: number | null; last: number | null; mid: number | null; spread: number | null; spread_pct: number | null; iv: number | null; delta: number | null; volume: number | null; open_interest: number | null; in_the_money: boolean };
export type OptionChain = { symbol: string; underlying_price: number | null; expiry: string | null; expirations: string[]; calls: OptionChainRow[]; puts: OptionChainRow[]; source: string; updated_at: string };
type O = Record<string, any>;
type Fetch = (url: string, init?: RequestInit) => Promise<Response>;

const r2 = (x: number) => Math.round(x * 100) / 100;
const r4 = (x: number) => Math.round(x * 10000) / 10000;
const n = (v: unknown): number | null => { const x = v && typeof v === "object" && "raw" in (v as O) ? (v as O).raw : v; return x === null || x === undefined || x === "" || !Number.isFinite(Number(x)) ? null : Number(x); };
export const unixToDate = (u: number) => new Date(u * 1000).toISOString().slice(0, 10);
export const dateToUnix = (d: string) => Math.floor(Date.parse(`${d}T00:00:00Z`) / 1000);
const yearsTo = (expiry: string, now: number) => Math.max((Date.parse(`${expiry}T20:00:00Z`) - now) / (365 * 86400_000), 1 / (365 * 24));

export function buildRow(kind: "call" | "put", c: O, expiry: string, S: number | null, now = Date.now()): OptionChainRow | null {
  const strike = n(c?.strike);
  if (strike === null) return null;
  const bid = n(c.bid), ask = n(c.ask), last = n(c.lastPrice ?? c.last);
  const iv = n(c.impliedVolatility ?? c.iv);
  const hasQuote = bid !== null && ask !== null && ask > 0 && ask >= bid;
  const mid = hasQuote ? r2((bid! + ask!) / 2) : last;
  const spread = hasQuote ? r2(ask! - bid!) : null;
  const spread_pct = spread !== null && mid ? r2((spread / mid) * 100) : null;
  let delta = n(c.delta);
  if (delta === null && S && S > 0) delta = r4(bsGreeks(kind, S, strike, yearsTo(expiry, now), iv && iv > 0.01 ? iv : DEFAULT_IV).delta);
  const itm = typeof c.inTheMoney === "boolean" ? c.inTheMoney : S !== null ? (kind === "call" ? S > strike : S < strike) : false;
  return { contract_symbol: String(c.contractSymbol ?? c.contract_symbol ?? `${kind}-${strike}-${expiry}`), strike, kind, expiry, bid, ask, last, mid, spread, spread_pct,
    iv: iv === null ? null : r4(iv), delta, volume: n(c.volume), open_interest: n(c.openInterest ?? c.open_interest), in_the_money: itm };
}

/** Parses a Yahoo v7 /finance/options payload. Returns null when unusable. */
export function parseYahooOptions(data: O, symbol: string, now = Date.now()): OptionChain | null {
  const res = data?.optionChain?.result?.[0];
  if (!res) return null;
  const S = n(res.quote?.regularMarketPrice);
  const expirations = (Array.isArray(res.expirationDates) ? res.expirationDates : []).map((u: unknown) => n(u)).filter((u: number | null): u is number => u !== null).map(unixToDate);
  const o = res.options?.[0];
  const expiry = o?.expirationDate ? unixToDate(n(o.expirationDate)!) : expirations[0] ?? null;
  if (!expiry || (!o?.calls?.length && !o?.puts?.length)) return null;
  const rows = (kind: "call" | "put", xs: O[]) => (xs ?? []).map((c) => buildRow(kind, c, expiry, S, now)).filter((x): x is OptionChainRow => !!x).sort((a, b) => a.strike - b.strike);
  return { symbol, underlying_price: S, expiry, expirations, calls: rows("call", o.calls), puts: rows("put", o.puts), source: "yahoo", updated_at: new Date(now).toISOString() };
}

/** Next N weekday expirations (synthetic). */
function nextWeekdays(now: number, count: number) {
  const out: string[] = [];
  for (let d = new Date(now); out.length < count; d = new Date(d.getTime() + 86400_000)) if (d.getUTCDay() !== 0 && d.getUTCDay() !== 6) out.push(d.toISOString().slice(0, 10));
  return out;
}

/** Synthetic ATM grid priced via Black-Scholes so the endpoint always returns a usable chain. */
export function syntheticChain(symbol: string, spot: number | null, expiry?: string | null, iv = DEFAULT_IV, now = Date.now()): OptionChain {
  const expirations = nextWeekdays(now, 5);
  const exp = expiry && /^\d{4}-\d{2}-\d{2}$/.test(expiry) ? expiry : expirations[0];
  const updated_at = new Date(now).toISOString();
  if (!spot || spot <= 0) return { symbol, underlying_price: null, expiry: exp, expirations, calls: [], puts: [], source: "synthetic", updated_at };
  const step = spot >= 200 ? 1 : spot >= 50 ? 0.5 : 0.25, atm = Math.round(spot / step) * step, t = yearsTo(exp, now);
  const mk = (kind: "call" | "put", K: number): OptionChainRow => {
    const px = blackScholes(kind, spot, K, t, iv, RATE), half = Math.max(0.01, r2(px * 0.02));
    const c = { contractSymbol: `${symbol}${exp.replace(/-/g, "").slice(2)}${kind === "call" ? "C" : "P"}${String(Math.round(K * 1000)).padStart(8, "0")}`, strike: K,
      bid: Math.max(0, r2(px - half)), ask: r2(px + half), lastPrice: r2(px), impliedVolatility: iv };
    return { ...buildRow(kind, c, exp, spot, now)!, volume: null, open_interest: null };
  };
  const ks = Array.from({ length: 21 }, (_, i) => r2(atm + (i - 10) * step));
  return { symbol, underlying_price: r2(spot), expiry: exp, expirations, calls: ks.map((k) => mk("call", k)), puts: ks.map((k) => mk("put", k)), source: "synthetic", updated_at };
}

const cache = new Map<string, { at: number; v: OptionChain }>();
export const CACHE_MS = 60_000;
export const _resetChainCache = () => cache.clear();

/** Yahoo query2 -> query1 -> synthetic. Never throws. */
export async function loadOptionsChain(symbol: string, expiry: string | null, opts: { fetcher?: Fetch; spot?: number | null; iv?: number | null; now?: number } = {}): Promise<OptionChain> {
  const sym = symbol.toUpperCase(), key = `${sym}:${expiry ?? ""}`, now = opts.now ?? Date.now();
  const hit = cache.get(key);
  if (hit && now - hit.at < CACHE_MS) return hit.v;
  const f: Fetch = opts.fetcher ?? ((u, i) => fetch(u, i));
  const qs = expiry ? `?date=${dateToUnix(expiry)}` : "";
  let chain: OptionChain | null = null;
  for (const host of ["query2", "query1"]) {
    try {
      const r = await f(`https://${host}.finance.yahoo.com/v7/finance/options/${encodeURIComponent(sym)}${qs}`, { headers: { "User-Agent": "Mozilla/5.0" }, cache: "no-store" });
      if (!r.ok) continue;
      chain = parseYahooOptions(await r.json(), sym, now);
      if (chain) break;
    } catch { /* try next */ }
  }
  if (!chain) chain = syntheticChain(sym, opts.spot ?? null, expiry, opts.iv && opts.iv > 0 ? opts.iv : DEFAULT_IV, now);
  cache.set(key, { at: now, v: chain });
  return chain;
}
