import { beforeEach, describe, expect, it, vi } from "vitest";

// Records every tagged-template query instead of touching Neon. No real DB is ever contacted.
const calls: { text: string; values: unknown[] }[] = [];
let rows: unknown[] = [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    calls.push({ text: strings.join("?"), values });
    if (strings[0].includes("INSERT INTO market_snapshots")) return Promise.resolve([{ symbol: values[0] }]);
    return Promise.resolve(rows);
  },
}));
vi.mock("@/lib/apns", async (orig) => ({
  ...(await orig<typeof import("@/lib/apns")>()),
  sendApnsAlert: vi.fn(async () => ({ configured: false, sent: 0, failed: 0, devices: 0, pruned: 0 })),
}));

const KEY = "ingest-key";
const post = (body: unknown, auth = `Bearer ${KEY}`) =>
  new Request("https://alena.example.com/api", {
    method: "POST", headers: { authorization: auth, "content-type": "application/json" },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });

beforeEach(() => {
  calls.length = 0; rows = [];
  process.env.INGEST_API_KEY = KEY;
  delete process.env.INGEST_HMAC_SECRET;
});

describe("ingest auth & JSON validation", () => {
  it("rejects missing/wrong bearer and bad JSON without touching the DB", async () => {
    const { POST } = await import("@/app/api/market/route");
    expect((await POST(post({ symbol: "SPY", price: 1 }, "Bearer nope"))).status).toBe(401);
    expect((await POST(post({ symbol: "SPY", price: 1 }, ""))).status).toBe(401);
    expect((await POST(post("{not json"))).status).toBe(400);
    expect((await POST(post("[1,2]"))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });
});

describe("market batch", () => {
  it("validates the whole batch before writing (no partial upserts)", async () => {
    const { POST } = await import("@/app/api/market/route");
    const res = await POST(post({ snapshots: [{ symbol: "SPY", price: 600 }, { symbol: "QQQ", price: "abc" }] }));
    expect(res.status).toBe(400);
    expect(calls).toHaveLength(0);
  });
  it("rejects an empty batch and upserts a valid one with parameterized values", async () => {
    const { POST } = await import("@/app/api/market/route");
    expect((await POST(post({ snapshots: [] }))).status).toBe(400);
    const res = await POST(post({ snapshots: [{ symbol: "spy'; DROP TABLE x;--", price: "600.5" }] }));
    expect(await res.json()).toEqual({ ok: true, upserted: 1 });
    expect(calls[0].text).not.toContain("DROP");
    expect(calls[0].values[0]).toBe("SPY'; DROP TABLE X;--");
    expect(calls[0].values[1]).toBe(600.5);
  });
});

describe("timestamps never reach Postgres unparsed", () => {
  it("heartbeat drops an invalid lease_expires_at and normalizes a valid one", async () => {
    const { POST } = await import("@/app/api/heartbeat/route");
    expect((await POST(post({ machine_id: "toaster" }))).status).toBe(400);
    await POST(post({ machine_id: "studio", lease_expires_at: "not-a-date" }));
    expect(calls[0].values[5]).toBeNull();
    calls.length = 0;
    await POST(post({ machine_id: "rogster", lease_expires_at: "2026-12-28 15:00:00+00" }));
    expect(calls[0].values[5]).toBe("2026-12-28T15:00:00.000Z");
    expect(calls[0].values[1]).toBe(2);
  });
  it("catalyst with a garbage published_at falls back to now() instead of a 500", async () => {
    const { POST } = await import("@/app/api/catalysts/route");
    rows = [];
    const res = await POST(post({ headline: "Fed", published_at: "yesterday-ish" }));
    expect(res.status).toBe(200);
    expect(calls[0].values[4]).toBeNull();
  });
});

describe("shadow", () => {
  it("rejects a bad trade before writing the strategy", async () => {
    const { POST } = await import("@/app/api/shadow/route");
    const res = await POST(post({ strategy: { id: "s1", name: "ORB" }, trade: { strategy_id: "s1", symbol: "SPY", side: "up" } }));
    expect(res.status).toBe(400);
    expect(calls).toHaveLength(0);
    expect((await POST(post({ strategy: "nope" }))).status).toBe(400);
  });
});

describe("devices", () => {
  it("validates token hex and environment", async () => {
    const { POST } = await import("@/app/api/devices/route");
    expect((await POST(post({ device_token: "xyz" }))).status).toBe(400);
    expect((await POST(post({ device_token: "a".repeat(64), environment: "staging" }))).status).toBe(400);
    const ok = await POST(post({ device_token: "AB".repeat(32), environment: "Sandbox" }));
    expect(await ok.json()).toMatchObject({ ok: true, environment: "sandbox", token_prefix: "abababab" });
  });
});
