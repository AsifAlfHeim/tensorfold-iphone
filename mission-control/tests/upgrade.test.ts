import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    calls.push({ text: strings.join("?"), values });
    return Promise.resolve([]);
  },
}));
const apnsMock = vi.fn(async (_i: unknown) => ({ configured: true, sent: 1, failed: 0, devices: 1, pruned: 0 }));
vi.mock("@/lib/apns", async (orig) => ({ ...(await orig<typeof import("@/lib/apns")>()), sendApnsAlert: (i: unknown) => apnsMock(i) }));
const fwd = vi.fn(async (_e: string, _d?: unknown) => ({ ok: true, status: 200, mode: "bearer" as const }));
vi.mock("@/lib/forward", () => ({ forwardToGrok: (e: string, d?: unknown) => fwd(e, d) }));

const KEY = "ingest-key";
const req = (body: unknown, method = "POST", auth = `Bearer ${KEY}`) =>
  new Request("https://alena.example.com/api", {
    method, headers: { authorization: auth, "content-type": "application/json" }, body: JSON.stringify(body),
  });
const get = (qs: string) => new Request(`https://alena.example.com/api/positions${qs}`, { headers: { authorization: `Bearer ${KEY}` } });

beforeEach(() => {
  calls.length = 0; apnsMock.mockClear(); fwd.mockClear();
  process.env.INGEST_API_KEY = KEY;
  delete process.env.INGEST_HMAC_SECRET;
});

describe("POST /api/alerts", () => {
  // Pin to a Wednesday noon ET so the US market-hours Grok gate is open.
  beforeEach(() => { vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(new Date("2026-12-23T17:00:00Z")); });
  afterEach(() => { vi.useRealTimers(); });
  it("rejects unauthenticated and missing event_type", async () => {
    const { POST } = await import("@/app/api/alerts/route");
    expect((await POST(req({ event_type: "x" }, "POST", "Bearer nope"))).status).toBe(401);
    expect((await POST(req({ symbol: "SPY" }))).status).toBe(400);
    expect((await POST(req({ event_type: "  " }))).status).toBe(400);
    expect(fwd).not.toHaveBeenCalled();
  });
  it("forwards to Grok and sends APNs with summary", async () => {
    const { POST } = await import("@/app/api/alerts/route");
    const res = await POST(req({ event_type: "stop_loss", symbol: "spy", price: 590.5, reason: "stop hit" }));
    expect(res.status).toBe(200);
    const j = await res.json();
    expect(j).toMatchObject({ ok: true, forwarded: true, apns: { sent: 1 } });
    expect(fwd.mock.calls[0][0]).toBe("stop_loss");
    const input = apnsMock.mock.calls[0][0] as { title: string; body: string };
    expect(input.title).toContain("SPY");
    expect(input.body).toContain("590.5");
    expect(input.body).toContain("stop hit");
  });
  it("returns 502 when webhook fails but APNs errors never break the response", async () => {
    const { POST } = await import("@/app/api/alerts/route");
    fwd.mockResolvedValueOnce({ ok: false, status: 500, mode: "bearer" });
    apnsMock.mockRejectedValueOnce(new Error("boom"));
    const res = await POST(req({ event_type: "vwap_break" }));
    expect(res.status).toBe(502);
    const j = await res.json();
    expect(j.ok).toBe(false);
    expect(j.apns.sent).toBe(0);
  });
});

describe("/api/positions upgrades", () => {
  it("PATCH delegates to POST and accepts aliases", async () => {
    const { PATCH } = await import("@/app/api/positions/route");
    const res = await PATCH(req({ symbol: "aapl", side: "long", quantity: 3, entry: 200, profitTarget: 220, stop_loss: 190 }, "PATCH"));
    expect(await res.json()).toEqual({ ok: true });
    expect(calls[0].values.slice(0, 6)).toEqual(["AAPL", "long", 3, 200, 220, 190]);
  });
  it("alias variants target / stop / profit_target", async () => {
    const { POST } = await import("@/app/api/positions/route");
    await POST(req({ symbol: "QQQ", side: "short", qty: 1, avg_entry: 500, target: 480, stop: 510 }));
    expect(calls[0].values.slice(4, 6)).toEqual([480, 510]);
    calls.length = 0;
    await POST(req({ symbol: "QQQ", side: "short", qty: 1, avg_entry: 500, profit_target: 470 }));
    expect(calls[0].values[4]).toBe(470);
  });
  it("PATCH still validates", async () => {
    const { PATCH } = await import("@/app/api/positions/route");
    expect((await PATCH(req({ symbol: "X", side: "long" }, "PATCH"))).status).toBe(400);
  });
  it("GET status=all returns all rows without status filter; default is open", async () => {
    const { GET } = await import("@/app/api/positions/route");
    expect((await GET(get("?status=all"))).status).toBe(200);
    expect(calls[0].text).not.toContain("WHERE");
    expect(calls[0].text).toContain("ORDER BY symbol");
    calls.length = 0;
    await GET(get(""));
    expect(calls[0].values).toEqual(["open"]);
    calls.length = 0;
    await GET(get("?status=closed"));
    expect(calls[0].values).toEqual(["closed"]);
  });
});
