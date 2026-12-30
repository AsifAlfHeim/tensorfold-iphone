import { sql } from "./db";
import { isObj, num, str, ts } from "./http";
import { addDays, closeSecs, etClock, etInstant, isTradingDay, latestSession, OPEN_SECS } from "./marketCalendar";
import { parseKeyLevels } from "./marketFields";
import { isOptionPosition, normalizePositionRow } from "./options";

export type Bar = {
  ts: string; open: number; high: number; low: number; close: number; volume: number;
  vwap: number | null; ema9: number | null; ema20: number | null; rsi14: number | null;
  /** Trading session the bar belongs to (America/New_York clock). Always populated by this module. */
  session?: BarSession;
};
export type BarSession = "pre" | "regular" | "post" | "overnight";
export type MarketSession = BarSession | "closed";
const PRE_SECS = 4 * 3600, POST_END_SECS = 20 * 3600;

/** Session for a bar timestamp. Daily ("1d") bars are always "regular". Honors early-close half-days. */
export function barSession(ts: string | Date, timeframe?: string | null): BarSession {
  if (timeframe === "1d") return "regular";
  const { date, secs } = etClock(ts instanceof Date ? ts : new Date(ts));
  const close = closeSecs(date);
  if (secs >= PRE_SECS && secs < OPEN_SECS) return "pre";
  if (secs >= OPEN_SECS && secs < close) return "regular";
  if (secs >= close && secs < POST_END_SECS) return "post";
  return "overnight";
}

/** Session right now; "closed" on weekends/holidays (overnight Sunday evening into a trading day still counts as overnight). */
export function currentSession(now = new Date()): MarketSession {
  const { date, secs } = etClock(now);
  const s = barSession(now);
  if (s === "overnight") {
    const next = secs >= POST_END_SECS ? addDays(date, 1) : date;
    return isTradingDay(next) ? "overnight" : "closed";
  }
  return isTradingDay(date) ? s : "closed";
}

export const tagSessions = <T extends { ts: string }>(bars: T[], timeframe?: string | null): (T & { session: BarSession })[] =>
  bars.map((b) => ({ ...b, session: barSession(b.ts, timeframe) }));

/** Summary of extended-hours activity for the latest session day in `bars`. */
export function extendedHoursSummary(bars: Bar[], timeframe?: string | null) {
  const last = bars.at(-1);
  const empty = { hasPreMarket: false, hasAfterHours: false, hasOvernight: false, regularClose: null as number | null, extendedLast: null as number | null, extendedChangePct: null as number | null };
  if (!last || timeframe === "1d") return { ...empty, regularClose: last?.close ?? null };
  const sess = (b: Bar) => b.session ?? barSession(b.ts, timeframe);
  const lastDay = etClock(new Date(last.ts)).date;
  const today = bars.filter((b) => etClock(new Date(b.ts)).date === lastDay);
  const regular = bars.filter((b) => sess(b) === "regular");
  const regularClose = regular.at(-1)?.close ?? null;
  const lastRegTs = regular.length ? Date.parse(regular.at(-1)!.ts) : -Infinity;
  const ext = bars.filter((b) => sess(b) !== "regular" && Date.parse(b.ts) > lastRegTs);
  const extendedLast = ext.at(-1)?.close ?? null;
  return {
    hasPreMarket: today.some((b) => sess(b) === "pre"),
    hasAfterHours: today.some((b) => sess(b) === "post"),
    hasOvernight: bars.some((b) => sess(b) === "overnight"),
    regularClose, extendedLast,
    extendedChangePct: extendedLast !== null && regularClose ? r(((extendedLast - regularClose) / regularClose) * 100, 2) : null,
  };
}
export type Range = "1d" | "5d" | "1m";
export const RANGES: Range[] = ["1d", "5d", "1m"];
export const TIMEFRAMES = ["1m", "5m", "15m", "1d"];
export const RANGE_TIMEFRAME: Record<Range, string> = { "1d": "5m", "5d": "15m", "1m": "1d" };
/** Intervals the provider supports for each range; anything else is rejected, not silently swapped. */
export const RANGE_INTERVALS: Record<Range, string[]> = { "1d": ["1m", "5m", "15m"], "5d": ["5m", "15m"], "1m": ["1d", "15m"] };
export const INTERVAL_MS: Record<string, number> = { "1m": 60_000, "5m": 300_000, "15m": 900_000, "1d": 86400_000 };
const YAHOO: Record<Range, { range: string; interval: string }> = {
  "1d": { range: "1d", interval: "5m" }, "5d": { range: "5d", interval: "15m" }, "1m": { range: "1mo", interval: "1d" },
};
/** Dashboard ticker -> Yahoo symbol: VIX -> ^VIX, share classes BRK.B -> BRK-B; crypto pairs (BTC-USD) and ^indices pass through. */
export function yahooSymbol(s: string) {
  const u = s.trim().toUpperCase();
  if (u === "VIX") return "^VIX";
  if (u.startsWith("^")) return u;
  return /^[A-Z]{1,5}\.[A-Z]{1,2}$/.test(u) ? u.replace(".", "-") : u;
}
export const yahooUrl = (symbol: string, range: Range, interval: string = YAHOO[range].interval, date?: string | null) =>
  yahooBaseUrl(symbol, range, interval, date) + (date || range === "1d" || range === "5d" ? "&includePrePost=true" : "");
const yahooBaseUrl = (symbol: string, range: Range, interval: string, date?: string | null) =>
  `https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(yahooSymbol(symbol))}?${date
    // Reach back a week so the replay has indicator warm-up and the previous close.
    ? `period1=${Math.floor(etInstant(addDays(date, -7), 0) / 1000)}&period2=${Math.floor(etInstant(addDays(date, 1), 0) / 1000)}` : `range=${YAHOO[range].range}`}&interval=${interval}`;
export const parseRange = (v: string | null): Range | null => (v === null || v === "" ? "1d" : RANGES.includes(v as Range) ? (v as Range) : null);

const r = (v: number, d = 4) => Math.round(v * 10 ** d) / 10 ** d;

/** Exponential moving average seeded with the SMA of the first `period` values. */
export function ema(values: number[], period: number): (number | null)[] {
  const out: (number | null)[] = values.map(() => null);
  if (values.length < period) return out;
  const k = 2 / (period + 1);
  let e = values.slice(0, period).reduce((a, b) => a + b, 0) / period;
  out[period - 1] = e;
  for (let i = period; i < values.length; i++) { e = values[i] * k + e * (1 - k); out[i] = e; }
  return out;
}

/** Wilder RSI. */
export function rsi(values: number[], period = 14): (number | null)[] {
  const out: (number | null)[] = values.map(() => null);
  if (values.length <= period) return out;
  let g = 0, l = 0;
  for (let i = 1; i <= period; i++) { const d = values[i] - values[i - 1]; if (d >= 0) g += d; else l -= d; }
  g /= period; l /= period;
  const val = () => (l === 0 ? (g === 0 ? 50 : 100) : 100 - 100 / (1 + g / l));
  out[period] = val();
  for (let i = period + 1; i < values.length; i++) {
    const d = values[i] - values[i - 1];
    g = (g * (period - 1) + Math.max(d, 0)) / period;
    l = (l * (period - 1) + Math.max(-d, 0)) / period;
    out[i] = val();
  }
  return out;
}

/** Cumulative VWAP (typical price). Intraday it starts at 9:30 ET each session; null before the open and until volume prints. */
export function vwap(bars: Pick<Bar, "ts" | "high" | "low" | "close" | "volume">[], resetDaily = true): (number | null)[] {
  let pv = 0, v = 0, day = "";
  return bars.map((b) => {
    const { date: d, secs } = etClock(new Date(b.ts));
    if (resetDaily && d !== day) { pv = 0; v = 0; day = d; }
    if (resetDaily && (secs < OPEN_SECS || secs >= closeSecs(d))) return null;
    const tp = (b.high + b.low + b.close) / 3;
    pv += tp * b.volume; v += b.volume;
    return v > 0 ? pv / v : null;
  });
}

export function withIndicators(raw: Omit<Bar, "vwap" | "ema9" | "ema20" | "rsi14" | "session">[], timeframe: string): Bar[] {
  const bars = [...raw].sort((a, b) => Date.parse(a.ts) - Date.parse(b.ts));
  const closes = bars.map((b) => b.close);
  const vw = vwap(bars, timeframe !== "1d");
  const e9 = ema(closes, 9), e20 = ema(closes, 20), rs = rsi(closes, 14);
  return bars.map((b, i) => ({
    ...b, vwap: vw[i] === null ? null : r(vw[i]!), ema9: e9[i] === null ? null : r(e9[i]!),
    ema20: e20[i] === null ? null : r(e20[i]!), rsi14: rs[i] === null ? null : r(rs[i]!, 2), session: barSession(b.ts, timeframe),
  }));
}

/** Average true range over the last `period` bars. */
export function atr(bars: Bar[], period = 14): number | null {
  if (bars.length < 2) return null;
  const trs: number[] = [];
  for (let i = 1; i < bars.length; i++) {
    const b = bars[i], pc = bars[i - 1].close;
    trs.push(Math.max(b.high - b.low, Math.abs(b.high - pc), Math.abs(b.low - pc)));
  }
  const tail = trs.slice(-period);
  return r(tail.reduce((a, b) => a + b, 0) / tail.length);
}

/** Parses a Yahoo v8 chart response into raw bars (drops null candles). */
export function parseYahoo(j: unknown): Omit<Bar, "vwap" | "ema9" | "ema20" | "rsi14">[] {
  const res = (j as any)?.chart?.result?.[0];
  const t: number[] = res?.timestamp ?? [];
  const q = res?.indicators?.quote?.[0] ?? {};
  const out: Omit<Bar, "vwap" | "ema9" | "ema20" | "rsi14">[] = [];
  t.forEach((sec, i) => {
    const o = q.open?.[i], h = q.high?.[i], l = q.low?.[i], c = q.close?.[i];
    if ([o, h, l, c].some((x) => x === null || x === undefined || !Number.isFinite(Number(x)))) return;
    out.push({ ts: new Date(sec * 1000).toISOString(), open: r(o), high: r(h), low: r(l), close: r(c), volume: Number(q.volume?.[i] ?? 0) || 0 });
  });
  return out;
}

export async function fetchYahooBars(symbol: string, range: Range, fetcher: typeof fetch = fetch, interval: string = RANGE_TIMEFRAME[range], date?: string | null): Promise<Bar[]> {
  const res = await fetcher(yahooUrl(symbol, range, interval, date), {
    headers: { "User-Agent": "Mozilla/5.0", Accept: "application/json" },
    cache: "no-store",
  });
  if (!res.ok) throw new Error(`yahoo ${res.status}`);
  return withIndicators(parseYahoo(await res.json()), interval);
}

/** Yahoo bars with fallbacks for empty windows (weekends, holidays, thin custom tickers): requested range -> 5d (last session) -> 1mo daily.
 *  Returns the first non-empty series plus which attempt served it. Throws only when every attempt failed. */
export async function fetchYahooBarsWithFallback(symbol: string, range: Range, fetcher: typeof fetch = fetch, interval: string = RANGE_TIMEFRAME[range], date?: string | null): Promise<{ bars: Bar[]; fallback: string | null; interval: string }> {
  const attempts: [Range, string, string | null][] = [[range, interval, null]];
  if (!date && range === "1d") attempts.push(["5d", interval === "1m" ? "5m" : interval === "15m" ? "15m" : "5m", "5d"]);
  if (!date && range !== "1m") attempts.push(["1m", "1d", "1mo-daily"]);
  let lastErr: unknown = null, anyOk = false;
  for (const [rg, iv, tag] of attempts) {
    try {
      let bars = await fetchYahooBars(symbol, rg, fetcher, iv, date);
      anyOk = true;
      if (!bars.length) continue;
      if (tag === "5d" && range === "1d") { const lastDay = etClock(new Date(bars.at(-1)!.ts)).date; bars = bars.filter((b) => etClock(new Date(b.ts)).date === lastDay); }
      return { bars, fallback: tag, interval: iv };
    } catch (e) { lastErr = e; }
  }
  if (!anyOk && lastErr) throw lastErr;
  return { bars: [], fallback: null, interval };
}

export type LiveQuote = { symbol: string; price: number | null; prev_close: number | null; day_change: number | null; day_change_pct: number | null;
  day_high: number | null; day_low: number | null; open: number | null; volume: number | null; currency: string | null; quote_as_of: string | null; session: MarketSession; source: "yahoo" };
/** Live quote from Yahoo v8 chart meta (+ regular-session bars for high/low). Never throws: returns null on any failure. */
export async function fetchLiveQuote(symbol: string, fetcher: typeof fetch = fetch, now = new Date()): Promise<LiveQuote | null> {
  try {
    const res = await fetcher(yahooUrl(symbol, "1d", "5m"), { headers: { "User-Agent": "Mozilla/5.0", Accept: "application/json" }, cache: "no-store" });
    if (!res.ok) return null;
    const j = await res.json();
    const meta = (j as any)?.chart?.result?.[0]?.meta ?? {};
    const bars = tagSessions(parseYahoo(j), "5m");
    const reg = bars.filter((b) => b.session === "regular");
    const price = f(meta.regularMarketPrice) ?? bars.at(-1)?.close ?? null;
    const prev = f(meta.chartPreviousClose) ?? f(meta.previousClose);
    if (price === null || price <= 0) return null;
    const hi = f(meta.regularMarketDayHigh) ?? (reg.length ? Math.max(...reg.map((b) => b.high)) : bars.length ? Math.max(...bars.map((b) => b.high)) : null);
    const lo = f(meta.regularMarketDayLow) ?? (reg.length ? Math.min(...reg.map((b) => b.low)) : bars.length ? Math.min(...bars.map((b) => b.low)) : null);
    const change = prev ? r(price - prev) : null;
    const t = f(meta.regularMarketTime);
    return { symbol: symbol.toUpperCase(), price: r(price), prev_close: prev, day_change: change, day_change_pct: change !== null && prev ? r((change / prev) * 100, 2) : null,
      day_high: hi, day_low: lo, open: (reg[0] ?? bars[0])?.open ?? null, volume: f(meta.regularMarketVolume), currency: typeof meta.currency === "string" ? meta.currency : null,
      quote_as_of: t ? new Date(t * 1000).toISOString() : bars.at(-1)?.ts ?? null, session: /-USD$/.test(symbol.toUpperCase()) ? "regular" : currentSession(now), source: "yahoo" };
  } catch { return null; }
}

/** Validates an ingest bar. Returns error string on failure. */
export function parseBar(b: unknown, i: number, defSymbol: string | null, defTf: string | null):
  ({ symbol: string; timeframe: string } & Bar) | string {
  if (!isObj(b)) return `bars[${i}] must be an object`;
  const symbol = (str(b.symbol) ?? defSymbol)?.toUpperCase();
  if (!symbol) return `bars[${i}].symbol required`;
  const timeframe = str(b.timeframe) ?? defTf ?? "5m";
  if (!TIMEFRAMES.includes(timeframe)) return `bars[${i}].timeframe must be 1m|5m|15m|1d`;
  const t = ts(b.ts);
  if (!t) return `bars[${i}].ts must be a timestamp`;
  const o: Record<string, number | null> = {};
  for (const k of ["open", "high", "low", "close"]) { const v = num(b[k]); if (v === null) return `bars[${i}].${k} must be a number`; o[k] = v; }
  for (const k of ["volume", "vwap", "ema9", "ema20", "rsi14"]) {
    if (b[k] === undefined || b[k] === null || b[k] === "") { o[k] = null; continue; }
    const v = num(b[k]); if (v === null) return `bars[${i}].${k} must be a number`; o[k] = v;
  }
  return { symbol, timeframe, ts: t, open: o.open!, high: o.high!, low: o.low!, close: o.close!, volume: o.volume ?? 0,
    vwap: o.vwap, ema9: o.ema9, ema20: o.ema20, rsi14: o.rsi14, session: barSession(t, timeframe) };
}

/** Parses `{symbol, timeframe, bars:[...]}` or `{bars:[{symbol,...}]}`. */
export function parseBarsBody(body: Record<string, unknown>) {
  if (!Array.isArray(body.bars)) return "bars must be an array";
  if (!body.bars.length) return "bars must not be empty";
  const parsed = body.bars.map((b, i) => parseBar(b, i, str(body.symbol), str(body.timeframe)));
  const err = parsed.find((p) => typeof p === "string");
  return err ? (err as string) : (parsed as ({ symbol: string; timeframe: string } & Bar)[]);
}

export async function upsertBars(bars: ({ symbol: string; timeframe: string } & Bar)[]) {
  const db = sql();
  for (const b of bars) {
    await db`
      INSERT INTO market_bars (symbol, timeframe, ts, open, high, low, close, volume, vwap, ema9, ema20, rsi14)
      VALUES (${b.symbol}, ${b.timeframe}, ${b.ts}, ${b.open}, ${b.high}, ${b.low}, ${b.close}, ${b.volume},
        ${b.vwap}, ${b.ema9}, ${b.ema20}, ${b.rsi14})
      ON CONFLICT (symbol, timeframe, ts) DO UPDATE SET open = EXCLUDED.open, high = EXCLUDED.high, low = EXCLUDED.low,
        close = EXCLUDED.close, volume = EXCLUDED.volume, vwap = COALESCE(EXCLUDED.vwap, market_bars.vwap),
        ema9 = COALESCE(EXCLUDED.ema9, market_bars.ema9), ema20 = COALESCE(EXCLUDED.ema20, market_bars.ema20),
        rsi14 = COALESCE(EXCLUDED.rsi14, market_bars.rsi14)`;
  }
  return bars.length;
}

const f = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
export const toBar = (row: Record<string, unknown>, timeframe?: string | null): Bar => ({
  ts: new Date(row.ts as string).toISOString(), open: Number(row.open), high: Number(row.high), low: Number(row.low),
  close: Number(row.close), volume: Number(row.volume ?? 0), vwap: f(row.vwap), ema9: f(row.ema9), ema20: f(row.ema20), rsi14: f(row.rsi14),
  session: barSession(new Date(row.ts as string), timeframe ?? (typeof row.timeframe === "string" ? row.timeframe : null)),
});

/** Overlays from latest market snapshot + matching open position. */
export function buildOverlays(symbol: string, snap: Record<string, any> | undefined, positions: Record<string, any>[]) {
  const kl = parseKeyLevels(typeof snap?.key_levels === "string" ? (() => { try { return JSON.parse(snap.key_levels); } catch { return null; } })() : snap?.key_levels);
  const mine = positions.filter((x) => String(x.symbol ?? "").toUpperCase() === symbol || String(x.underlying ?? "").toUpperCase() === symbol);
  const p = mine.find((x) => !isOptionPosition(x));
  // Option entries, targets and stops are premiums ($1.25), not underlying prices ($600): keep them off the price axis.
  const options = mine.filter((x) => isOptionPosition(x)).map((x) => {
    const o = normalizePositionRow(x);
    return { price_basis: "option_premium" as const, entry: f(o.avg_entry) || null, target: f(o.target_price), stop: f(o.trailing_stop ?? o.stop_price), side: x.side ?? null,
      strategy_name: x.strategy_name ?? null, strikes: (o.legs as { strike: number | null }[]).map((l) => l.strike).filter((k): k is number => k !== null) };
  });
  return {
    orb_high: f(snap?.orb_high), orb_low: f(snap?.orb_low),
    support: (kl?.support ?? []) as number[], resistance: (kl?.resistance ?? []) as number[],
    position: p ? { entry: f(p.avg_entry), target: f(p.target_price), stop: f(p.trailing_stop ?? p.stop_price), side: p.side ?? null, strategy_name: p.strategy_name ?? null } : null,
    ...(options.length ? { option_positions: options } : {}),
  };
}

/** Stats: the stored quote wins unless it is older than the newest bar. A quote from a later session than that bar (before
 *  the open, or while today's daily bar is missing) never borrows the bar's day range or VWAP. */
export function buildStats(bars: Bar[], snap: Record<string, any> | undefined, timeframe: string) {
  const last = bars[bars.length - 1];
  const day = (ms: number) => etClock(new Date(ms)).date;
  const barDay = (b: Bar) => day(Date.parse(b.ts));
  const lastDay = last ? barDay(last) : null;
  const snapRawAt = snap?.quote_as_of ?? snap?.updated_at;
  const snapMs = snapRawAt ? new Date(snapRawAt).getTime() : NaN;
  // An undated quote is accepted (legacy rows). The newest bar may lead the quote by up to 60s.
  const quote = snap && (!last || !snapRawAt || snapMs >= Date.parse(last.ts) - 60_000) ? snap : undefined;
  const quotePrice = f(quote?.price) || null, quoteDay = quotePrice && Number.isFinite(snapMs) ? day(snapMs) : null;
  const newSession = lastDay !== null && quoteDay !== null && quoteDay > lastDay && isTradingDay(quoteDay);
  // The watcher's change before the open still counts from the session before last, so use the newest bar's close instead.
  const followsLast = newSession && latestSession(new Date(etInstant(quoteDay!, 0))) === lastDay;
  const sess = !last || newSession ? [] : timeframe === "1d" ? [last] : bars.filter((b) => barDay(b) === lastDay);
  const priorClose = timeframe === "1d" ? bars[bars.length - 2]?.close : bars.filter((b) => barDay(b) !== lastDay).at(-1)?.close; // today's open is not a previous close
  const prevClose = newSession ? (followsLast ? last.close : undefined) : priorClose;
  const price = quotePrice ?? last?.close ?? null;
  const calcChange = price !== null && price > 0 && prevClose ? r(price - prevClose) : null;
  const calcPct = calcChange !== null && prevClose ? r((calcChange / prevClose) * 100, 2) : null;
  return {
    price, day_change: followsLast ? calcChange : f(quote?.day_change) ?? calcChange,
    day_change_pct: followsLast ? calcPct : f(quote?.day_change_pct) ?? calcPct,
    day_high: f(quote?.day_high) ?? (sess.length ? Math.max(...sess.map((b) => b.high)) : null),
    day_low: f(quote?.day_low) ?? (sess.length ? Math.min(...sess.map((b) => b.low)) : null),
    rvol: f(quote?.rvol), atr: f(quote?.atr) ?? atr(bars),
    vwap: f(quote?.vwap) ?? (newSession ? null : last?.vwap) ?? null, ema9: f(quote?.ema9) ?? last?.ema9 ?? null,
    ema20: f(quote?.ema20) ?? last?.ema20 ?? null, rsi14: f(quote?.rsi_14) ?? last?.rsi14 ?? null,
  };
}

/** Freshness of the newest bar against where the tape should be right now. */
export function barFreshness(bars: Bar[], timeframe: string, now = new Date()) {
  const last = bars.at(-1);
  if (!last) return { last_bar_at: null, session_date: null, is_stale: true };
  const session = latestSession(now), lastDay = etClock(new Date(last.ts)).date;
  if (timeframe === "1d") return { last_bar_at: last.ts, session_date: lastDay, is_stale: lastDay < addDays(session, -4) };
  const step = INTERVAL_MS[timeframe] ?? 300_000, tape = Math.min(now.getTime(), etInstant(session, closeSecs(session)));
  // The newest bar is stamped at its start, and the feed needs one more interval to deliver it.
  return { last_bar_at: last.ts, session_date: lastDay, is_stale: Date.parse(last.ts) < tape - 2 * step - 60_000 };
}

/** Full GET payload. Serves Neon bars, refreshing from Yahoo when they are missing or behind the tape.
 *  `date` replays one past session: levels come from that session's own bars, never from today's snapshot or positions. */
export async function loadBars(symbol: string, range: Range, fetcher: typeof fetch = fetch, opts: { interval?: string | null; date?: string | null; now?: Date } = {}) {
  const date = opts.date ?? null, now = opts.now ?? new Date();
  const timeframe = opts.interval ?? (date ? "5m" : RANGE_TIMEFRAME[range]);
  const db = sql();
  const since = date ? new Date(etInstant(addDays(date, -7), 0)).toISOString() : new Date(now.getTime() - ({ "1d": 4, "5d": 9, "1m": 40 }[range]) * 86400_000).toISOString();
  const until = new Date(date ? etInstant(addDays(date, 1), 0) : now.getTime() + 86400_000).toISOString();
  const rows = ((await db`SELECT * FROM market_bars WHERE symbol = ${symbol} AND timeframe = ${timeframe} AND ts >= ${since} AND ts < ${until} ORDER BY ts ASC`) ?? []) as Record<string, unknown>[];
  let bars = rows.map((row) => toBar(row, timeframe));
  let source = "neon", fallback: string | null = null, actualTimeframe = timeframe;
  const day = (b: Bar) => etClock(new Date(b.ts)).date;
  // Neon often stores regular-hours bars only. Refresh from Yahoo (includePrePost) when the latest
  // intraday day has no pre/post/overnight bars, even if the regular tape is still fresh.
  const latestDay = bars.length ? day(bars[bars.length - 1]) : null;
  const missingExtended = timeframe !== "1d" && latestDay !== null && !bars.some((b) => day(b) === latestDay && (b.session ?? "regular") !== "regular");
  if (date ? !bars.some((b) => day(b) === date) : (barFreshness(bars, timeframe, now).is_stale || missingExtended)) {
    try {
      const got = await fetchYahooBarsWithFallback(symbol, range, fetcher, timeframe, date);
      // A daily fallback cannot be merged into an intraday series; only use it when nothing else exists.
      const fresh = got.interval === timeframe ? got.bars : bars.length ? [] : got.bars;
      if (got.fallback && fresh.length) fallback = got.fallback;
      if (fresh.length) {
        if (got.interval !== timeframe) actualTimeframe = got.interval;
        const byTs = new Map(bars.map((b) => [b.ts, b]));
        for (const b of fresh) byTs.set(b.ts, { ...b, vwap: b.vwap ?? byTs.get(b.ts)?.vwap ?? null });
        // Recompute over the merged series so EMAs and RSI are continuous across the seam.
        bars = bars.length ? withIndicators([...byTs.values()], actualTimeframe) : fresh;
        if (!fallback || fallback === "5d") await upsertBars(fresh.map((b) => ({ ...b, symbol, timeframe: actualTimeframe }))).catch(() => 0);
      }
      if (fresh.length || !bars.length) source = "yahoo";
    } catch (e) {
      console.error("[bars]", symbol, timeframe, e instanceof Error ? e.message : "fetch failed");
      if (!bars.length) source = "none";
    }
  }
  const freshness = date ? { last_bar_at: bars.filter((b) => day(b) === date).at(-1)?.ts ?? null, session_date: date, is_stale: false } : barFreshness(bars, actualTimeframe, now);
  // Stats need the prior session's close, so compute them before trimming to the visible range.
  const all = bars, days = [...new Set(all.map(day))];
  if (date) bars = all.filter((b) => day(b) === date);
  else if (range !== "1m" && actualTimeframe !== "1d") { const keep = new Set(days.slice(range === "1d" ? -1 : -5)); bars = all.filter((b) => keep.has(day(b))); }
  else { const from = etClock(new Date(now.getTime() - 31 * 86400_000)).date; bars = all.filter((b) => day(b) >= from); }
  const ext = { currentSession: currentSession(now), extendedHours: extendedHoursSummary(bars, actualTimeframe) };
  const base = { symbol, range, timeframe: actualTimeframe, requested_timeframe: timeframe, source, fallback, ...freshness, ...ext };
  // Day stats (change, high/low, prior close) stay on regular-session bars so extended prints don't skew them.
  const reg = (xs: Bar[]) => (actualTimeframe === "1d" ? xs : xs.filter((b) => (b.session ?? barSession(b.ts, actualTimeframe)) === "regular"));
  if (date) {
    const orb = actualTimeframe === "1d" ? [] : bars.filter((b) => { const m = etClock(new Date(b.ts)).secs; return m >= OPEN_SECS && m < OPEN_SECS + 35 * 60; });
    const overlays = { orb_high: orb.length ? Math.max(...orb.map((b) => b.high)) : null, orb_low: orb.length ? Math.min(...orb.map((b) => b.low)) : null,
      support: [] as number[], resistance: [] as number[], position: null };
    return { ...base, replay_date: date, overlays, stats: buildStats(bars.length ? reg(all.filter((b) => day(b) <= date)) : [], undefined, actualTimeframe), bars };
  }
  const [snaps, positions] = (await Promise.all([
    db`SELECT * FROM market_snapshots WHERE symbol = ${symbol} LIMIT 1`,
    db`SELECT * FROM position_monitors WHERE status = 'open' AND (UPPER(symbol) = ${symbol} OR UPPER(COALESCE(underlying, '')) = ${symbol}) ORDER BY updated_at DESC NULLS LAST`,
  ]).catch(() => [[], []])) as Record<string, any>[][];
  const snap = (snaps ?? [])[0];
  return { ...base, overlays: buildOverlays(symbol, snap, positions ?? []), stats: buildStats(reg(all).length ? reg(all) : all, snap, actualTimeframe), bars };
}
