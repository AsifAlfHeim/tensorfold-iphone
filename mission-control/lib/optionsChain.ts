import { daysToExpiry, etClock, isCalendarDate, nextTradingDays } from "./marketCalendar";
import { blackScholes, bsGreeks, DEFAULT_IV, MIN_IV, RATE } from "./optionsPayoff";
/** Round 5: live options chain from Yahoo with synthetic Black-Scholes fallback (never throws). */
export type OptionChainRow = { contract_symbol: string; strike: number; kind: "call" | "put"; expiry: string; bid: number | null; ask: number | null; last: number | null; mid: number | null; spread: number | null; spread_pct: number | null; iv: number | null; delta: number | null; volume: number | null; open_interest: number | null; in_the_money: boolean;
  /** Where `mid` came from: a two-sided quote, the model, or null when only a (possibly stale) last trade exists. */
  price_source?: "quote" | "last" | "model" | null };
export type OptionChain = { symbol: string; underlying_price: number | null; expiry: string | null; expirations: string[]; calls: OptionChainRow[]; puts: OptionChainRow[]; source: string; updated_at: string;
  /** ok = provider quotes; estimated = Black-Scholes prices, not tradable quotes; empty = provider lists nothing; unavailable = no usable data. */
  status: ChainStatus; error: ChainError | null;
  /** Human-readable status line for empty/fallback states. */
  note?: string | null };
export type ChainStatus = "ok" | "estimated" | "empty" | "unavailable";
export type ChainError = { code: "upstream_unavailable" | "missing_spot" | "expiry_not_listed" | "expired" | "expirations_unavailable" | "no_options" | "internal"; message: string; retryable: boolean };
type O = Record<string, any>;
type Fetch = (url: string, init?: RequestInit) => Promise<Response>;

const r2 = (x: number) => Math.round(x * 100) / 100;
const r4 = (x: number) => Math.round(x * 10000) / 10000;
const n = (v: unknown): number | null => { const x = v && typeof v === "object" && "raw" in (v as O) ? (v as O).raw : v; return x === null || x === undefined || x === "" || !Number.isFinite(Number(x)) ? null : Number(x); };
export const unixToDate = (u: number) => new Date(u * 1000).toISOString().slice(0, 10);
export const dateToUnix = (d: string) => Math.floor(Date.parse(`${d}T00:00:00Z`) / 1000);
const yearsTo = (expiry: string, now: number) => daysToExpiry(expiry, new Date(now)) / 365;

export function buildRow(kind: "call" | "put", c: O, expiry: string, S: number | null, now = Date.now()): OptionChainRow | null {
  const strike = n(c?.strike);
  if (strike === null || strike <= 0) return null;
  // 0 x 0 is how the provider reports "no market", not a free option.
  const rawBid = n(c.bid), rawAsk = n(c.ask), noMarket = !rawAsk || rawAsk <= 0;
  const bid = noMarket ? null : rawBid, ask = noMarket ? null : rawAsk, last = n(c.lastPrice ?? c.last);
  const rawIv = n(c.impliedVolatility ?? c.iv), iv = rawIv !== null && rawIv > MIN_IV ? rawIv : null;
  const hasQuote = bid !== null && ask !== null && ask > 0 && ask >= bid;
  const mid = hasQuote ? r2((bid + ask) / 2) : null;
  const spread = hasQuote ? r2(ask - bid) : null;
  const spread_pct = spread !== null && mid ? r2((spread / mid) * 100) : null;
  let delta = n(c.delta);
  if (delta === null && S && S > 0) delta = r4(bsGreeks(kind, S, strike, yearsTo(expiry, now), iv ?? DEFAULT_IV).delta);
  const itm = typeof c.inTheMoney === "boolean" ? c.inTheMoney : S !== null ? (kind === "call" ? S > strike : S < strike) : false;
  return { contract_symbol: String(c.contractSymbol ?? c.contract_symbol ?? `${kind}-${strike}-${expiry}`), strike, kind, expiry, bid, ask, last, mid, spread, spread_pct,
    iv: iv === null ? null : r4(iv), delta, volume: n(c.volume), open_interest: n(c.openInterest ?? c.open_interest), in_the_money: itm,
    price_source: hasQuote ? "quote" : last !== null ? "last" : null };
}

/** Parses a Yahoo v7 /finance/options payload. Returns null when unusable. */
export function parseYahooOptions(data: O, symbol: string, now = Date.now()): OptionChain | null {
  const res = data?.optionChain?.result?.[0];
  if (!res) return null;
  const S = n(res.quote?.regularMarketPrice);
  const expirations = (Array.isArray(res.expirationDates) ? res.expirationDates : []).map((u: unknown) => n(u)).filter((u: number | null): u is number => u !== null).map(unixToDate);
  const o = res.options?.[0];
  const optionExpiry = n(o?.expirationDate);
  const expiry = optionExpiry !== null ? unixToDate(optionExpiry) : expirations[0] ?? null;
  if (!expiry || !o) return null;
  const rows = (kind: "call" | "put", xs: O[]) => (xs ?? []).map((c) => buildRow(kind, c, expiry, S, now)).filter((x): x is OptionChainRow => !!x).sort((a, b) => a.strike - b.strike);
  const calls = rows("call", o.calls), puts = rows("put", o.puts);
  return { symbol, underlying_price: S, expiry, expirations, calls, puts, source: "yahoo", updated_at: new Date(now).toISOString(),
    status: calls.length || puts.length ? "ok" : "empty", error: null };
}

const DAILY_EXPIRY = new Set(["SPY", "QQQ"]);
/** Structured no-data chain: always the same shape, never contracts from another symbol or expiry. */
export const unavailableChain = (symbol: string, expiry: string | null, error: ChainError, extra: Partial<Pick<OptionChain, "underlying_price" | "expirations" | "source">> = {}, now = Date.now()): OptionChain =>
  ({ symbol, underlying_price: null, expiry, expirations: [], calls: [], puts: [], source: "unavailable", updated_at: new Date(now).toISOString(), status: "unavailable", error, ...extra });

/** Model-priced ATM grid for when quotes are down. Marked `estimated`; without a spot price it is an explicit error state.
 *  Expirations come from `listed` when known. Only SPY/QQQ list every trading day; for other symbols none are invented. */
export function syntheticChain(symbol: string, spot: number | null, expiry?: string | null, iv = DEFAULT_IV, now = Date.now(), listed: string[] = []): OptionChain {
  const expirations = listed.length ? listed : DAILY_EXPIRY.has(symbol) ? nextTradingDays(new Date(now), 5) : [];
  const exp = isCalendarDate(expiry) ? expiry : expirations[0] ?? null;
  const updated_at = new Date(now).toISOString();
  if (!spot || spot <= 0) return unavailableChain(symbol, exp, { code: "missing_spot", message: `Chain unavailable: no ${symbol} price`, retryable: true }, { expirations, source: "synthetic" }, now);
  if (!exp) return unavailableChain(symbol, null, { code: "expirations_unavailable", message: `Expirations unavailable for ${symbol}`, retryable: true }, { underlying_price: r2(spot), source: "synthetic" }, now);
  const step = spot >= 200 ? 1 : spot >= 50 ? 0.5 : 0.25, atm = Math.round(spot / step) * step, t = yearsTo(exp, now);
  const mk = (kind: "call" | "put", K: number): OptionChainRow | null => {
    const px = blackScholes(kind, spot, K, t, iv, RATE), half = Math.max(0.01, r2(px * 0.02));
    const c = { contractSymbol: `${symbol}${exp.replace(/-/g, "").slice(2)}${kind === "call" ? "C" : "P"}${String(Math.round(K * 1000)).padStart(8, "0")}`, strike: K,
      bid: Math.max(0, r2(px - half)), ask: r2(px + half), lastPrice: r2(px), impliedVolatility: iv };
    const row = buildRow(kind, c, exp, spot, now);
    return row && { ...row, volume: null, open_interest: null, price_source: "model" };
  };
  const ks = Array.from({ length: 21 }, (_, i) => r2(atm + (i - 10) * step)).filter((k) => k > 0);
  const side = (kind: "call" | "put") => ks.map((k) => mk(kind, k)).filter((x): x is OptionChainRow => x !== null);
  return { symbol, underlying_price: r2(spot), expiry: exp, expirations, calls: side("call"), puts: side("put"), source: "synthetic", updated_at, status: "estimated",
    error: { code: "upstream_unavailable", message: "Live quotes unavailable. Prices are model estimates, not tradable quotes.", retryable: true } };
}

const cache = new Map<string, { at: number; v: OptionChain }>();
export const CACHE_MS = 60_000;
/** Failures are cached briefly so a recovered provider shows up on the next retry. */
export const FAIL_CACHE_MS = 10_000;
export const _resetChainCache = () => cache.clear();
/** Never key by symbol alone: another expiry's contracts would be served under the selected date. */
export const chainKey = (symbol: string, expiry: string | null) => `${symbol.toUpperCase()}|${expiry ?? ""}`;
/** Real expirations seen from the provider for this symbol, newest response first. */
function listedExpirations(symbol: string, today: string): string[] {
  const hits = [...cache].filter(([k, x]) => k.startsWith(`${symbol}|`) && x.v.source === "yahoo").sort((a, b) => b[1].at - a[1].at);
  return (hits[0]?.[1].v.expirations ?? []).filter((e) => e >= today);
}

/** Crypto pairs, FX and indices without listed equity options. */
export const hasNoListedOptions = (symbol: string) => /-(USD|USDT|EUR|BTC)$/.test(symbol.toUpperCase()) || /=X$/.test(symbol.toUpperCase());
export const noOptionsChain = (symbol: string, spot: number | null = null, now = Date.now()): OptionChain =>
  ({ ...unavailableChain(symbol, null, { code: "no_options", message: `${symbol} has no listed options`, retryable: false }, { underlying_price: spot, source: "none" }, now), status: "empty", note: `${symbol} has no listed options. Charts and quotes still work.` });
/** True when Yahoo answered for the symbol but lists zero expirations (no options market). */
export const yahooListsNoOptions = (data: O) => { const res = data?.optionChain?.result?.[0]; return !!res && (!Array.isArray(res.expirationDates) || !res.expirationDates.length) && !res.options?.[0]?.calls?.length; };
const withNote = (c: OptionChain): OptionChain => ({ ...c, note: c.note ?? (c.error ? c.error.message : null) });

/** Yahoo query2 -> query1 -> labelled model estimate or structured error. Never throws. */
export async function loadOptionsChain(symbol: string, expiry: string | null, opts: { fetcher?: Fetch; spot?: number | null; iv?: number | null; now?: number } = {}): Promise<OptionChain> {
  const sym = symbol.toUpperCase(), key = chainKey(sym, expiry), now = opts.now ?? Date.now();
  const hit = cache.get(key);
  if (hit && now - hit.at < (hit.v.source === "yahoo" ? CACHE_MS : FAIL_CACHE_MS)) return hit.v;
  const put = (raw: OptionChain) => {
    const v = withNote(raw);
    cache.set(key, { at: now, v });
    // A default request resolves to a concrete expiry; share it so tapping that expiry is instant and consistent.
    if (!expiry && v.expiry && v.source === "yahoo") cache.set(chainKey(sym, v.expiry), { at: now, v });
    return v;
  };
  const listed = listedExpirations(sym, etClock(new Date(now)).date);
  if (expiry && daysToExpiry(expiry, new Date(now)) <= 0)
    return put(unavailableChain(sym, expiry, { code: "expired", message: `${expiry} has expired`, retryable: false }, { underlying_price: opts.spot ?? null, expirations: listed }, now));
  if (hasNoListedOptions(sym)) return put(noOptionsChain(sym, opts.spot ?? null, now));
  const f: Fetch = opts.fetcher ?? ((u, i) => fetch(u, i));
  const qs = expiry ? `?date=${dateToUnix(expiry)}` : "";
  for (const host of ["query2", "query1"]) {
    try {
      const r = await f(`https://${host}.finance.yahoo.com/v7/finance/options/${encodeURIComponent(sym)}${qs}`, { headers: { "User-Agent": "Mozilla/5.0" }, cache: "no-store", signal: AbortSignal.timeout(5000) });
      if (!r.ok) continue;
      const data = await r.json();
      if (yahooListsNoOptions(data)) return put(noOptionsChain(sym, n(data?.optionChain?.result?.[0]?.quote?.regularMarketPrice) ?? opts.spot ?? null, now));
      const chain = parseYahooOptions(data, sym, now);
      if (!chain) continue;
      if (expiry && chain.expiry !== expiry)
        return put(unavailableChain(sym, expiry, { code: "expiry_not_listed", message: `${sym} has no contracts for ${expiry}`, retryable: false }, { underlying_price: chain.underlying_price, expirations: chain.expirations }, now));
      return put(chain);
    } catch (e) {
      console.error("[options-chain]", host, e instanceof Error ? e.message : "request failed"); // try next host
    }
  }
  return put(syntheticChain(sym, opts.spot ?? null, expiry, opts.iv && opts.iv > 0 ? opts.iv : DEFAULT_IV, now, listed));
}
