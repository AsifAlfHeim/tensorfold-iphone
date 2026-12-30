import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

type Row = Record<string, unknown>;
const calls: { text: string; values: unknown[] }[] = [];
let open: Row[] = [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    if (/^\s*SELECT symbol, underlying, legs/.test(text)) return Promise.resolve(open);
    if (/^\s*UPDATE position_monitors SET status/.test(text)) {
      const wantsOption = text.includes("<> 'equity'");
      return Promise.resolve(open.filter((r) => values.includes(r.symbol) && (r.instrument_type !== "equity") === wantsOption).map(() => ({ id: 1 })));
    }
    return Promise.resolve([]);
  },
}));
vi.mock("@/lib/migrate", async (original) => ({ ...(await original<object>()), ensurePositionsSchema: async () => {} }));
vi.mock("@/lib/tickerHistory", async (original) => ({ ...(await original<object>()), safeRecord: async () => {} }));

const legs = [{ strike: 100, option_type: "call", side: "buy", qty: 1, expiry: "2027-01-15" }];
const post = async (body: Row) => {
  const { POST } = await import("@/app/api/positions/route");
  return (await POST(new Request("https://x/api/positions", { method: "POST", body: JSON.stringify(body),
    headers: { authorization: "Bearer test-key", "content-type": "application/json" } }))).json();
};
const option = { symbol: "XYZ", side: "long", qty: 1, avg_entry: 2, instrument_type: "option", underlying: "XYZ", legs };
const inserted = () => calls.find((c) => c.text.includes("INSERT INTO position_monitors"))?.values[0];

beforeEach(() => { calls.length = 0; open = []; process.env.INGEST_API_KEY = "test-key"; });
afterEach(() => { vi.useRealTimers(); });

describe("position mirror keys", () => {
  it("still updates and closes an option row stored without legs", async () => {
    open = [{ symbol: "XYZ", underlying: "XYZ", legs: [], instrument_type: "option" }];
    expect(await post({ ...option, status: "closed" })).toEqual({ ok: true, closed: true });
    calls.length = 0;
    await post(option);
    expect(inserted()).toBe("XYZ");
  });
  it("an option close never reaches shares at the same ticker", async () => {
    open = [{ symbol: "XYZ", underlying: null, legs: [], instrument_type: "equity" }];
    expect(await post({ ...option, status: "closed" })).toEqual({ ok: true, closed: false });
  });
});

describe("live quote fallback for rows without a source time", () => {
  const now = new Date("2026-12-30T16:00:00Z");
  const rows = [{ symbol: "SPY", price: 1, updated_at: now.toISOString(), quote_as_of: null }];
  it("shares one provider request between pollers", async () => {
    const { withLiveFallback } = await import("@/lib/marketLive");
    const fetcher = vi.fn(async () => new Response(JSON.stringify({ chart: { result: [{
      meta: { regularMarketPrice: 9, regularMarketTime: now.getTime() / 1000 }, timestamp: [], indicators: { quote: [{}] } }] } }))) as unknown as typeof fetch;
    const all = await Promise.all([1, 2, 3].map(() => withLiveFallback(rows, now, fetcher)));
    expect(all.map(([r]) => r.price)).toEqual([9, 9, 9]);
    expect(fetcher).toHaveBeenCalledTimes(1);
    await withLiveFallback(rows, new Date(now.getTime() + 15_000), fetcher);
    expect(fetcher).toHaveBeenCalledTimes(2);
  });
  it("returns the stored row when the provider hangs", async () => {
    vi.useFakeTimers();
    const { withLiveFallback } = await import("@/lib/marketLive");
    const pending = withLiveFallback(rows, now, (() => new Promise(() => {})) as unknown as typeof fetch);
    await vi.advanceTimersByTimeAsync(4000);
    expect(await pending).toEqual(rows);
  });
});
