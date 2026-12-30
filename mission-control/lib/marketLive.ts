import { fetchLiveQuote, type LiveQuote } from "./marketBars";
import { isSnapshotStale, quoteTime } from "./marketCalendar";

const QUOTE_TTL_MS = 15_000, QUOTE_TIMEOUT_MS = 4000;
const shared = new WeakMap<typeof fetch, Map<string, { at: number; quote: Promise<LiveQuote | null> }>>();

/** A row without a source time always needs a live quote, so pollers share one provider request per symbol and never wait on a hung one. */
function liveQuote(symbol: string, fetcher: typeof fetch, now: Date): Promise<LiveQuote | null> {
  const cache = shared.get(fetcher) ?? new Map<string, { at: number; quote: Promise<LiveQuote | null> }>();
  shared.set(fetcher, cache);
  const hit = cache.get(symbol), t = now.getTime();
  if (hit && t >= hit.at && t - hit.at < QUOTE_TTL_MS) return hit.quote;
  const quote = Promise.race([
    fetchLiveQuote(symbol, fetcher, now).catch(() => null),
    new Promise<null>((resolve) => setTimeout(() => resolve(null), QUOTE_TIMEOUT_MS)),
  ]);
  cache.set(symbol, { at: t, quote });
  return quote;
}

/** Any stale snapshot (older than 60s during regular hours, or predating latest close off-hours) is overlaid with a fresher live quote. */
export async function withLiveFallback<T extends Record<string, unknown>>(snapshots: T[], now = new Date(), fetcher: typeof fetch = fetch): Promise<T[]> {
  return Promise.all(snapshots.map(async (row) => {
    if (!isSnapshotStale(row.quote_as_of, now) || typeof row.symbol !== "string") return row;
    const q = await liveQuote(row.symbol, fetcher, now);
    if (!q || !(typeof q.price === "number" && q.price > 0)) return row;
    const time = quoteTime(q.quote_as_of, now.getTime());
    if (time === null || time < (quoteTime(row.quote_as_of, now.getTime()) ?? 0)) return row;
    const asOf = new Date(time).toISOString();
    return { ...row, price: q.price, day_change: q.day_change ?? row.day_change, day_change_pct: q.day_change_pct ?? row.day_change_pct,
      day_high: q.day_high ?? row.day_high, day_low: q.day_low ?? row.day_low, volume: q.volume ?? row.volume,
      updated_at: asOf, quote_as_of: asOf, quote_source: "live_fallback" };
  }));
}
