import { afterEach, describe, expect, it, vi } from "vitest";

let rows: unknown[] = [];
vi.mock("@/lib/db", () => ({ sql: () => (_s: TemplateStringsArray, ..._v: unknown[]) => Promise.resolve(rows) }));
vi.mock("@/lib/migrate", async (orig) => Object.fromEntries(Object.keys(await orig<object>()).map((k) => [k, async () => {}])));
vi.mock("@/lib/watchlistData", () => ({ loadWatchlist: async () => [] }));
vi.mock("@/lib/underlyingPrice", () => ({ lastCloses: async () => new Map(), withUnderlyingPrices: async (x: unknown) => x }));

import { isSnapshotStale } from "@/lib/marketCalendar";
import { HYBRID_ALLOCATION, HYBRID_GUARDRAILS, ACTIVE_STRATEGIES } from "@/lib/playbookGuide";

const OPEN_NOW = new Date("2026-12-28T15:00:00Z"); // Mon 10:00 AM ET
const yahoo = (price: number) => ({ ok: true, json: async () => ({ chart: { result: [{ meta: { regularMarketPrice: price, chartPreviousClose: price - 2,
  regularMarketDayHigh: price + 1, regularMarketDayLow: price - 3, regularMarketVolume: 1234, regularMarketTime: OPEN_NOW.getTime() / 1000 }, timestamp: [], indicators: { quote: [{}] } }] } }) });

process.env.INGEST_API_KEY = "k";
afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); rows = []; });

describe("isSnapshotStale", () => {
  it("market hours: >60s stale, <=60s fresh, missing stale", () => {
    expect(isSnapshotStale(new Date(OPEN_NOW.getTime() - 61_000).toISOString(), OPEN_NOW)).toBe(true);
    expect(isSnapshotStale(new Date(OPEN_NOW.getTime() - 60_000).toISOString(), OPEN_NOW)).toBe(false);
    expect(isSnapshotStale(null, OPEN_NOW)).toBe(true);
  });
  it("after-hours and weekends: close-time quotes are fresh, mid-session or missing quotes are stale", () => {
    // 3:55 PM ET on Mon Dec 28 checked at 5:00 PM ET -> fresh (within 15m of 4:00 PM close)
    expect(isSnapshotStale("2026-12-28T20:55:00Z", new Date("2026-12-28T22:00:00Z"))).toBe(false);
    // 10:15 AM ET on Mon Dec 28 checked at 5:00 PM ET -> stale (not the close)
    expect(isSnapshotStale("2026-12-28T15:15:00Z", new Date("2026-12-28T22:00:00Z"))).toBe(true);
    // Week-old or missing quote on weekend -> stale
    expect(isSnapshotStale("2026-12-20T10:00:00Z", new Date("2026-12-26T16:00:00Z"))).toBe(true);
    expect(isSnapshotStale(null, new Date("2026-12-27T16:00:00Z"))).toBe(true);
  });
});

describe("live fallback", () => {
  const staleRow = { symbol: "NVDA", price: 100, day_change: 1, day_change_pct: 1, vwap: 99, updated_at: new Date(OPEN_NOW.getTime() - 4 * 3600_000).toISOString() };
  it("/api/market overlays a live quote on a stale snapshot", async () => {
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(OPEN_NOW);
    vi.stubGlobal("fetch", vi.fn(async () => yahoo(150)));
    rows = [staleRow];
    const { GET } = await import("@/app/api/market/route");
    const body = await (await GET(new Request("https://x/api/market", { headers: { authorization: "Bearer k" } }))).json();
    const s = body.snapshots.find((r: any) => r.symbol === "NVDA");
    expect(s).toMatchObject({ price: 150, day_change: 2, day_high: 151, day_low: 147, vwap: 99, quote_source: "live_fallback" });
    expect(s.updated_at).toBe(OPEN_NOW.toISOString());
  });
  it("/api/market keeps the row when the live fetch fails", async () => {
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(OPEN_NOW);
    vi.stubGlobal("fetch", vi.fn(async () => { throw new Error("down"); }));
    rows = [staleRow];
    const { GET } = await import("@/app/api/market/route");
    const body = await (await GET(new Request("https://x/api/market", { headers: { authorization: "Bearer k" } }))).json();
    expect(body.snapshots[0]).toMatchObject({ price: 100 });
    expect(body.snapshots[0].quote_source).toBeUndefined();
  });
  it("loadTickerDetail overrides a stale snapshot with the live quote", async () => {
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(OPEN_NOW);
    rows = [staleRow];
    const { loadTickerDetail } = await import("@/lib/tickerDetail");
    const d: any = await loadTickerDetail("NVDA", (async () => yahoo(150)) as any);
    expect(d.snapshot).toMatchObject({ price: 150, day_high: 151, day_low: 147, vwap: 99, quote_source: "live_fallback" });
    expect(d.quote.price).toBe(150);
  });
});

describe("4-Tier Hybrid allocation", () => {
  it("is 55/25/15/5 with guardrails", () => {
    expect(HYBRID_ALLOCATION.map((t) => t.pct)).toEqual([55, 25, 15, 5]);
    expect(ACTIVE_STRATEGIES.map((x) => x.allocationPct)).toEqual([55, 25, 15, 5]);
    expect(HYBRID_GUARDRAILS).toEqual({ bpReserveUsd: 50, dailyEquityLossCapPct: 25, pauseAfterConsecutiveLosses: 2 });
  });
});
