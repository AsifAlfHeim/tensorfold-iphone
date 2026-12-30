import { describe, expect, it, vi } from "vitest";
import { underlyingQuotes } from "@/lib/underlyingPrice";
import { withLiveFallback } from "@/lib/marketLive";

const now = Date.parse("2026-12-28T16:00:00Z");
const old = new Date(now - 3600_000).toISOString();
const rows = [
  { symbol: "SPY", price: 12, updated_at: new Date(now), quote_as_of: old },
  { symbol: "QQQ", price: 15, updated_at: new Date(now), quote_as_of: null },
  { symbol: "DIA", price: 17, updated_at: new Date(now), quote_as_of: new Date(now + 1000) },
];
vi.mock("@/lib/db", () => ({ sql: () => async () => rows }));
const fetcher = vi.fn(async () => new Response(JSON.stringify({ chart: { result: [{
  meta: { regularMarketPrice: 1, regularMarketTime: now / 1000 - 7200 }, timestamp: [], indicators: { quote: [{}] },
}] } })));

describe("quote age", () => {
  it("tries a provider on delayed, missing and future timestamps without promoting older prices", async () => {
    const result = await underlyingQuotes(rows, { now, fetcher });
    expect(fetcher).toHaveBeenCalledTimes(3);
    expect(result.SPY).toMatchObject({ live: false, price: 12, at: old });
    expect(result.QQQ.live).toBe(false);
    expect(result.DIA.live).toBe(false);
    expect(await withLiveFallback(rows.slice(0, 1), new Date(now), fetcher)).toEqual(rows.slice(0, 1));
  });
});

it("matches the native early close, holiday and DST boundaries", async () => {
  const { currentSession } = await import("@/lib/marketBars");
  const { sessionPhase } = await import("@/lib/sessionPhase");
  expect(sessionPhase(new Date("2026-11-27T17:30:00Z")).label).toBe("12:20 PM Closeout");
  expect(currentSession(new Date("2026-11-27T18:00:00Z"))).toBe("post");
  expect(currentSession(new Date("2027-01-01T16:00:00Z"))).toBe("closed");
  expect(currentSession(new Date("2026-03-06T13:30:00Z"))).toBe("pre");
  expect(currentSession(new Date("2026-03-09T13:30:00Z"))).toBe("regular");
});
