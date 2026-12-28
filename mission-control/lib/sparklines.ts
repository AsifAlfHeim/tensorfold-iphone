import { sql } from "./db";
import { barSession, currentSession, fetchYahooBarsWithFallback, type Bar } from "./marketBars";
import { etClock } from "./marketCalendar";
import { normalizeTicker } from "./watchlist";

/** Round 7: batched intraday sparklines for Watchlist + history rows. */
export type Sparkline = { points: number[]; price: number | null; changePct: number | null; session: string; updatedAt: string | null };
export const MAX_SPARK_SYMBOLS = 60;
export const SPARK_CACHE_MS = 60_000;
export const SPARK_BATCH = 6;
const MAX_POINTS = 78;

/** Splits on commas/whitespace, maps option contracts ("SPY 600C") to their base, uppercases, de-duplicates, caps at 60. */
export function parseSparkSymbols(raw: string | null | undefined): string[] {
  const out: string[] = [];
  for (const part of String(raw ?? "").split(/[,\s]+/)) {
    const s = normalizeTicker(part.split(":")[0]);
    if (s && !out.includes(s)) out.push(s);
    if (out.length >= MAX_SPARK_SYMBOLS) break;
  }
  return out;
}

/** Downsamples closes to at most `max` points, always keeping the last one. */
export function downsample(xs: number[], max = MAX_POINTS): number[] {
  if (xs.length <= max) return xs;
  const step = (xs.length - 1) / (max - 1);
  return Array.from({ length: max }, (_, i) => xs[Math.round(i * step)]);
}

const r2 = (x: number) => Math.round(x * 100) / 100;
/** Bars (latest session day) -> sparkline. changePct is vs the prior day's last close when present, else vs the first point. */
export function toSparkline(bars: Pick<Bar, "ts" | "close" | "session">[], now = new Date()): Sparkline {
  const ok = bars.filter((b) => Number.isFinite(b.close) && b.close > 0);
  const last = ok.at(-1);
  if (!last) return { points: [], price: null, changePct: null, session: currentSession(now), updatedAt: null };
  const day = (b: { ts: string }) => etClock(new Date(b.ts)).date, lastDay = day(last);
  const today = ok.filter((b) => day(b) === lastDay), prev = ok.filter((b) => day(b) !== lastDay).at(-1)?.close ?? null;
  const base = prev ?? today[0].close;
  return { points: downsample(today.map((b) => b.close)), price: last.close, changePct: base ? r2(((last.close - base) / base) * 100) : null,
    session: last.session ?? barSession(last.ts), updatedAt: new Date(last.ts).toISOString() };
}

export type SparkLoader = (symbol: string) => Promise<Pick<Bar, "ts" | "close" | "session">[]>;

/** Neon 5m bars for the last few days; Yahoo (with weekend/after-hours fallbacks) when Neon has fewer than 2. */
export const defaultSparkLoader: SparkLoader = async (symbol) => {
  const since = new Date(Date.now() - 5 * 86400_000).toISOString();
  const rows = (await sql()`SELECT ts, close FROM market_bars WHERE symbol = ${symbol} AND timeframe = '5m' AND ts >= ${since} ORDER BY ts ASC`.catch(() => [])) as Record<string, unknown>[];
  const db = (rows ?? []).map((r) => { const ts = new Date(r.ts as string).toISOString(); return { ts, close: Number(r.close), session: barSession(ts) }; });
  const fresh = db.length && Date.now() - Date.parse(db.at(-1)!.ts) < 30 * 60_000;
  if (db.length >= 2 && fresh) return db;
  try {
    const { bars } = await fetchYahooBarsWithFallback(symbol, "5d", fetch, "5m");
    return bars.length >= 2 ? bars : db;
  } catch { return db; }
};

const cache = new Map<string, { at: number; v: Sparkline }>();
export const _resetSparkCache = () => cache.clear();

/** Runs `fn` over `items` with at most `size` in flight. */
export async function inBatches<T, R>(items: T[], size: number, fn: (x: T) => Promise<R>): Promise<R[]> {
  const out: R[] = [];
  for (let i = 0; i < items.length; i += size) out.push(...(await Promise.all(items.slice(i, i + size).map(fn))));
  return out;
}

/** Cached (60s) batched sparklines. Never throws; a failed symbol yields an empty sparkline. */
export async function loadSparklines(symbols: string[], opts: { loader?: SparkLoader; now?: number; batch?: number } = {}): Promise<Record<string, Sparkline>> {
  const now = opts.now ?? Date.now(), loader = opts.loader ?? defaultSparkLoader;
  const out: Record<string, Sparkline> = {};
  const missing = symbols.filter((s) => { const hit = cache.get(s); if (hit && now - hit.at < SPARK_CACHE_MS) { out[s] = hit.v; return false; } return true; });
  await inBatches(missing, opts.batch ?? SPARK_BATCH, async (s) => {
    const v = await loader(s).then((bars) => toSparkline(bars, new Date(now))).catch(() => toSparkline([], new Date(now)));
    // Empty results are cached briefly via the same window; the next minute retries.
    cache.set(s, { at: now, v }); out[s] = v;
  });
  return Object.fromEntries(symbols.map((s) => [s, out[s]]));
}
