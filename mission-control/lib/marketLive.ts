import { fetchLiveQuote } from "./marketBars";
import { isSnapshotStale } from "./marketCalendar";

/** During regular hours, any snapshot older than 60s is overlaid with a live quote (failures keep the stored row). */
export async function withLiveFallback<T extends Record<string, unknown>>(snapshots: T[], now = new Date(), fetcher: typeof fetch = fetch): Promise<T[]> {
  return Promise.all(snapshots.map(async (row) => {
    if (!isSnapshotStale(row.updated_at, now) || typeof row.symbol !== "string") return row;
    const q = await fetchLiveQuote(row.symbol, fetcher, now).catch(() => null);
    if (!q || !(typeof q.price === "number" && q.price > 0)) return row;
    const asOf = q.quote_as_of ?? now.toISOString();
    return { ...row, price: q.price, day_change: q.day_change ?? row.day_change, day_change_pct: q.day_change_pct ?? row.day_change_pct,
      day_high: q.day_high ?? row.day_high, day_low: q.day_low ?? row.day_low, volume: q.volume ?? row.volume,
      updated_at: asOf, quote_as_of: asOf, quote_source: "live_fallback" };
  }));
}
