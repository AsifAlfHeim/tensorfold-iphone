import { fetchLiveQuote } from "./marketBars";
import { isSnapshotStale, quoteTime } from "./marketCalendar";

/** Any stale snapshot (older than 60s during regular hours, or predating latest close off-hours) is overlaid with a fresher live quote. */
export async function withLiveFallback<T extends Record<string, unknown>>(snapshots: T[], now = new Date(), fetcher: typeof fetch = fetch): Promise<T[]> {
  return Promise.all(snapshots.map(async (row) => {
    if (!isSnapshotStale(row.quote_as_of, now) || typeof row.symbol !== "string") return row;
    const q = await fetchLiveQuote(row.symbol, fetcher, now).catch(() => null);
    if (!q || !(typeof q.price === "number" && q.price > 0)) return row;
    const time = quoteTime(q.quote_as_of, now.getTime());
    if (time === null || time < (quoteTime(row.quote_as_of, now.getTime()) ?? 0)) return row;
    const asOf = new Date(time).toISOString();
    return { ...row, price: q.price, day_change: q.day_change ?? row.day_change, day_change_pct: q.day_change_pct ?? row.day_change_pct,
      day_high: q.day_high ?? row.day_high, day_low: q.day_low ?? row.day_low, volume: q.volume ?? row.volume,
      updated_at: asOf, quote_as_of: asOf, quote_source: "live_fallback" };
  }));
}
