import { sql } from "./db";
import { isObj, num, str, ts } from "./http";
import { parseKeyLevels } from "./marketFields";

export type Bar = {
  ts: string; open: number; high: number; low: number; close: number; volume: number;
  vwap: number | null; ema9: number | null; ema20: number | null; rsi14: number | null;
};
export type Range = "1d" | "5d" | "1m";
export const RANGES: Range[] = ["1d", "5d", "1m"];
export const TIMEFRAMES = ["1m", "5m", "15m", "1d"];
export const RANGE_TIMEFRAME: Record<Range, string> = { "1d": "5m", "5d": "15m", "1m": "1d" };
const YAHOO: Record<Range, { range: string; interval: string }> = {
  "1d": { range: "1d", interval: "5m" }, "5d": { range: "5d", interval: "15m" }, "1m": { range: "1mo", interval: "1d" },
};
export const yahooSymbol = (s: string) => (s.toUpperCase() === "VIX" ? "^VIX" : s.toUpperCase());
export const yahooUrl = (symbol: string, range: Range) =>
  `https://query1.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(yahooSymbol(symbol))}?range=${YAHOO[range].range}&interval=${YAHOO[range].interval}`;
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

/** Cumulative VWAP (typical price), reset at each new US/Eastern session for intraday timeframes. */
export function vwap(bars: Pick<Bar, "ts" | "high" | "low" | "close" | "volume">[], resetDaily = true): (number | null)[] {
  let pv = 0, v = 0, day = "";
  return bars.map((b) => {
    const d = new Date(b.ts).toLocaleDateString("en-US", { timeZone: "America/New_York" });
    if (resetDaily && d !== day) { pv = 0; v = 0; day = d; }
    const tp = (b.high + b.low + b.close) / 3;
    pv += tp * b.volume; v += b.volume;
    return v > 0 ? pv / v : tp;
  });
}

export function withIndicators(raw: Omit<Bar, "vwap" | "ema9" | "ema20" | "rsi14">[], timeframe: string): Bar[] {
  const bars = [...raw].sort((a, b) => Date.parse(a.ts) - Date.parse(b.ts));
  const closes = bars.map((b) => b.close);
  const vw = vwap(bars, timeframe !== "1d");
  const e9 = ema(closes, 9), e20 = ema(closes, 20), rs = rsi(closes, 14);
  return bars.map((b, i) => ({
    ...b, vwap: vw[i] === null ? null : r(vw[i]!), ema9: e9[i] === null ? null : r(e9[i]!),
    ema20: e20[i] === null ? null : r(e20[i]!), rsi14: rs[i] === null ? null : r(rs[i]!, 2),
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

export async function fetchYahooBars(symbol: string, range: Range, fetcher: typeof fetch = fetch): Promise<Bar[]> {
  const res = await fetcher(yahooUrl(symbol, range), {
    headers: { "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36", Accept: "application/json" },
    cache: "no-store",
  });
  if (!res.ok) throw new Error(`yahoo ${res.status}`);
  return withIndicators(parseYahoo(await res.json()), RANGE_TIMEFRAME[range]);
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
    vwap: o.vwap, ema9: o.ema9, ema20: o.ema20, rsi14: o.rsi14 };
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
export const toBar = (row: Record<string, unknown>): Bar => ({
  ts: new Date(row.ts as string).toISOString(), open: Number(row.open), high: Number(row.high), low: Number(row.low),
  close: Number(row.close), volume: Number(row.volume ?? 0), vwap: f(row.vwap), ema9: f(row.ema9), ema20: f(row.ema20), rsi14: f(row.rsi14),
});

/** Overlays from latest market snapshot + matching open position. */
export function buildOverlays(symbol: string, snap: Record<string, any> | undefined, positions: Record<string, any>[]) {
  const kl = parseKeyLevels(typeof snap?.key_levels === "string" ? (() => { try { return JSON.parse(snap.key_levels); } catch { return null; } })() : snap?.key_levels);
  const p = positions.find((x) => String(x.symbol ?? "").toUpperCase() === symbol || String(x.underlying ?? "").toUpperCase() === symbol);
  return {
    orb_high: f(snap?.orb_high), orb_low: f(snap?.orb_low),
    support: (kl?.support ?? []) as number[], resistance: (kl?.resistance ?? []) as number[],
    position: p ? { entry: f(p.avg_entry), target: f(p.target_price), stop: f(p.trailing_stop ?? p.stop_price), side: p.side ?? null, strategy_name: p.strategy_name ?? null } : null,
  };
}

/** Stats: prefers latest snapshot values, falls back to bar math. */
export function buildStats(bars: Bar[], snap: Record<string, any> | undefined, timeframe: string) {
  const last = bars[bars.length - 1];
  const day = (iso: string) => new Date(iso).toLocaleDateString("en-US", { timeZone: "America/New_York" });
  const sess = last ? (timeframe === "1d" ? [last] : bars.filter((b) => day(b.ts) === day(last.ts))) : [];
  const prevClose = last ? (timeframe === "1d" ? bars[bars.length - 2]?.close : bars.filter((b) => day(b.ts) !== day(last.ts)).at(-1)?.close ?? sess[0]?.open) : undefined;
  const price = f(snap?.price) ?? last?.close ?? null;
  const calcChange = price !== null && prevClose ? r(price - prevClose) : null;
  const dayChange = f(snap?.day_change) ?? calcChange;
  const dayChangePct = f(snap?.day_change_pct) ?? (calcChange !== null && prevClose ? r((calcChange / prevClose) * 100, 2) : null);
  return {
    price, day_change: dayChange, day_change_pct: dayChangePct,
    day_high: f(snap?.day_high) ?? (sess.length ? Math.max(...sess.map((b) => b.high)) : null),
    day_low: f(snap?.day_low) ?? (sess.length ? Math.min(...sess.map((b) => b.low)) : null),
    rvol: f(snap?.rvol), atr: f(snap?.atr) ?? atr(bars),
    vwap: f(snap?.vwap) ?? last?.vwap ?? null, ema9: f(snap?.ema9) ?? last?.ema9 ?? null,
    ema20: f(snap?.ema20) ?? last?.ema20 ?? null, rsi14: f(snap?.rsi_14) ?? last?.rsi14 ?? null,
  };
}

/** Full GET payload. Fetches from Yahoo and caches into Neon when Neon has nothing for (symbol, timeframe). */
export async function loadBars(symbol: string, range: Range, fetcher: typeof fetch = fetch) {
  const timeframe = RANGE_TIMEFRAME[range];
  const db = sql();
  const since = new Date(Date.now() - ({ "1d": 4, "5d": 9, "1m": 40 }[range]) * 86400_000).toISOString();
  const rows = ((await db`SELECT * FROM market_bars WHERE symbol = ${symbol} AND timeframe = ${timeframe} AND ts >= ${since} ORDER BY ts ASC`) ?? []) as Record<string, unknown>[];
  let bars = rows.map(toBar);
  let source = "neon";
  if (!bars.length) {
    try {
      bars = await fetchYahooBars(symbol, range, fetcher);
      source = "yahoo";
      if (bars.length) await upsertBars(bars.map((b) => ({ ...b, symbol, timeframe }))).catch(() => 0);
    } catch { source = "none"; bars = []; }
  }
  if (range === "1d" && bars.length) {
    const day = (iso: string) => new Date(iso).toLocaleDateString("en-US", { timeZone: "America/New_York" });
    const lastDay = day(bars[bars.length - 1].ts);
    bars = bars.filter((b) => day(b.ts) === lastDay);
  }
  const [snaps, positions] = (await Promise.all([
    db`SELECT * FROM market_snapshots WHERE symbol = ${symbol} LIMIT 1`,
    db`SELECT * FROM position_monitors WHERE status = 'open' AND (UPPER(symbol) = ${symbol} OR UPPER(COALESCE(underlying, '')) = ${symbol}) ORDER BY updated_at DESC NULLS LAST`,
  ]).catch(() => [[], []])) as Record<string, any>[][];
  const snap = (snaps ?? [])[0];
  return { symbol, range, timeframe, source, overlays: buildOverlays(symbol, snap, positions ?? []), stats: buildStats(bars, snap, timeframe), bars };
}
