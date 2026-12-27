import { beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
let rows: unknown[] = [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    calls.push({ text: strings.join("?"), values });
    return Promise.resolve(rows);
  },
}));

const KEY = "ingest-key";
const req = (method: string, body?: unknown, auth = `Bearer ${KEY}`) =>
  new Request("https://alena.example.com/api", {
    method, headers: { authorization: auth, "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });

beforeEach(() => { calls.length = 0; rows = []; process.env.INGEST_API_KEY = KEY; delete process.env.INGEST_HMAC_SECRET; });

const SPY = { symbol: "spy", price: 600.5, change_pct: 0.4, catalyst: "CPI", predicted_direction: "bullish", confidence: 0.72,
  day_type_fit: "Trend/Catalyst", levels: { vwap: 599, orb_high: 601, orb_low: null }, playbook_strategy: "ORB",
  source: "watcher", notes: "n", updated_at: "2026-12-22T15:00:00Z" };

describe("/api/focus", () => {
  it("requires auth on GET and POST", async () => {
    const { GET, POST } = await import("@/app/api/focus/route");
    expect((await GET(req("GET", undefined, "Bearer nope"))).status).toBe(401);
    expect((await POST(req("POST", { item: SPY }, ""))).status).toBe(401);
    expect(calls).toHaveLength(0);
  });

  it("validates enums before any write", async () => {
    const { POST } = await import("@/app/api/focus/route");
    for (const bad of [{ ...SPY, predicted_direction: "up" }, { ...SPY, day_type_fit: "Trend" }, { ...SPY, source: "robinhood" },
      { ...SPY, price: "abc" }, { ...SPY, confidence: 140 }, { ...SPY, levels: { vwap: "x" } }, { ...SPY, symbol: "" }])
      expect((await POST(req("POST", { items: [bad] }))).status).toBe(400);
    expect((await POST(req("POST", { replace_source: "nope", items: [SPY] }))).status).toBe(400);
    expect((await POST(req("POST", { replace_source: "brokerage_manager", items: [SPY] }))).status).toBe(400);
    expect((await POST(req("POST", {}))).status).toBe(400);
    expect(calls.filter((c) => /focus_items/.test(c.text) && !/CREATE/.test(c.text))).toHaveLength(0);
  });

  it("accepts items[] + item, replace_source and clear_stale; normalizes confidence and nulls", async () => {
    const { POST } = await import("@/app/api/focus/route");
    const res = await POST(req("POST", { items: [SPY], item: { symbol: "QQQ", price: null }, replace_source: "watcher", clear_stale: true }));
    expect(await res.json()).toEqual({ ok: true, upserted: 2, symbols: ["SPY", "QQQ"] });
    const texts = calls.map((c) => c.text);
    expect(texts.findIndex((t) => /DELETE FROM focus_items WHERE source = \?$/.test(t.trim()))).toBeLessThan(texts.findIndex((t) => /INSERT INTO focus_items/.test(t)));
    expect(texts.some((t) => /updated_at < now\(\) - make_interval/.test(t))).toBe(true);
    const ins = calls.filter((c) => /INSERT INTO focus_items/.test(c.text));
    expect(ins[0].values.slice(0, 7)).toEqual(["SPY", "watcher", 600.5, 0.4, "CPI", "bullish", 72]);
    expect(JSON.parse(ins[0].values[8] as string)).toEqual({ vwap: 599, orb_high: 601, orb_low: null, support: null, resistance: null });
    expect(ins[1].values.slice(0, 4)).toEqual(["QQQ", "watcher", null, null]);
    expect(ins[1].values[5]).toBe("neutral");
  });

  it("GET orders brokerage_manager and SPY/QQQ first, then newest", async () => {
    const { GET } = await import("@/app/api/focus/route");
    const r = (symbol: string, source: string, at: string) => ({ symbol, source, updated_at: at, levels: {}, price: "1.5", confidence: null, predicted_direction: "bullish", day_type_fit: "Mixed" });
    rows = [r("NVDA", "watcher", "2026-12-22T16:00:00Z"), r("QQQ", "watcher", "2026-12-22T15:00:00Z"), r("AMD", "brokerage_manager", "2026-12-22T14:00:00Z"),
      r("SPY", "watcher", "2026-12-22T13:00:00Z"), r("TSLA", "watcher", "2026-12-22T17:00:00Z")];
    const body = await (await GET(req("GET"))).json();
    expect(body.items.map((i: { symbol: string }) => i.symbol)).toEqual(["AMD", "SPY", "QQQ", "TSLA", "NVDA"]);
    expect(body.items[0].price).toBe(1.5);
    expect(body.items[0].confidence).toBeNull();
    expect(body.updated_at).toBe("2026-12-22T17:00:00.000Z");
  });
});

describe("shadow VIX exclusion", () => {
  it("rejects VIX strategies and trades", async () => {
    const { POST } = await import("@/app/api/shadow/route");
    expect((await POST(req("POST", { strategy: { id: "orb:vix", name: "ORB (VIX)" } }))).status).toBe(400);
    expect((await POST(req("POST", { trade: { strategy_id: "ema:spy", symbol: "vix", side: "long", entry_price: 17 } }))).status).toBe(400);
    expect((await POST(req("POST", { trade: { strategy_id: "VWAP:VIX", symbol: "SPY", side: "long", entry_price: 17 } }))).status).toBe(400);
    expect(calls).toHaveLength(0);
    expect((await POST(req("POST", { strategy: { id: "orb:spy", name: "ORB (SPY)" } }))).status).toBe(200);
  });
  it("filters VIX from GET and the leaderboard SQL", async () => {
    const { GET } = await import("@/app/api/shadow/route");
    rows = [{ id: "orb:spy" }, { id: "ema:vix" }, { id: "vwap:qqq" }];
    const body = await (await GET(req("GET"))).json();
    expect(body.leaderboard.map((r: { id: string }) => r.id)).toEqual(["orb:spy", "vwap:qqq"]);
    expect(calls.find((c) => /FROM shadow_strategies s/.test(c.text))!.text).toMatch(/NOT LIKE '%:vix'/);
  });
  it("migration prunes legacy VIX rows", async () => {
    const { SHADOW_CLEANUP_DDL, FOCUS_DDL } = await import("@/lib/migrate");
    expect(SHADOW_CLEANUP_DDL).toContain("DELETE FROM shadow_trades WHERE UPPER(symbol) = 'VIX' OR LOWER(strategy_id) LIKE '%:vix'");
    expect(SHADOW_CLEANUP_DDL).toContain("DELETE FROM shadow_strategies WHERE LOWER(id) LIKE '%:vix'");
    expect(FOCUS_DDL[0]).toMatch(/PRIMARY KEY \(symbol, source\)/);
  });
});

describe("market ordering", () => {
  it("puts SPY first, QQQ second", async () => {
    const { GET } = await import("@/app/api/market/route");
    rows = [{ symbol: "AAPL" }, { symbol: "QQQ" }, { symbol: "SPY" }, { symbol: "VIX" }];
    const body = await (await GET(req("GET"))).json();
    expect(body.snapshots.map((r: { symbol: string }) => r.symbol)).toEqual(["SPY", "QQQ", "AAPL", "VIX"]);
    expect(body.missing_core).toEqual([]);
    rows = [{ symbol: "VIX" }];
    expect((await (await GET(req("GET"))).json()).missing_core).toEqual(["SPY", "QQQ"]);
  });
});

describe("heartbeat temp_c / thermal_state", () => {
  it("keeps temp_c null and validates thermal_state", async () => {
    const { readTelemetry } = await import("@/app/api/heartbeat/route");
    expect(readTelemetry({ temp_c: null, thermal_state: "Serious" }).telemetry).toMatchObject({ temp_c: null, thermal_state: "serious" });
    expect(readTelemetry({ meta: { thermal_state: "hot" } }).telemetry.thermal_state).toBeNull();
    expect(readTelemetry({ temp_c: 47.25 }).telemetry.temp_c).toBe(47.25);
  });
  it("GET surfaces thermal_state from meta and never coerces temp_c", async () => {
    const { GET } = await import("@/app/api/heartbeat/route");
    rows = [{ machine_id: "studio", temp_c: null, meta: { thermal_state: "fair" }, last_seen: new Date().toISOString(), gaming_mode: false }];
    const m = (await (await GET(req("GET"))).json()).machines[0];
    expect(m.temp_c).toBeNull();
    expect(m.thermal_state).toBe("fair");
  });
});

describe("hub helpers", () => {
  it("formats temperature without fake zeros", async () => {
    const { tempC } = await import("@/components/format");
    expect(tempC(null)).toBe("—"); expect(tempC(undefined)).toBe("—"); expect(tempC(47.26)).toBe("47.3°C");
  });
  it("counts down to 3:15 PM ET", async () => {
    const { closeoutCountdown } = await import("@/lib/hub");
    expect(closeoutCountdown(new Date("2026-12-22T19:00:00Z"))).toMatchObject({ state: "counting", seconds: 75 * 60 });
    expect(closeoutCountdown(new Date("2026-12-22T20:20:00Z")).state).toBe("flatten");
    expect(closeoutCountdown(new Date("2026-12-26T18:00:00Z")).state).toBe("weekend");
  });
  it("computes live position risk and house money", async () => {
    const { positionRisk } = await import("@/lib/hub");
    const p = { side: "long", qty: 2, avg_entry: 100, stop_price: 95, target_price: 110, scale_out_price: 104 };
    expect(positionRisk(p, 105)).toEqual({ price: 105, pnl_usd: 10, pnl_pct: 5, progress_pct: 66.67, house_money: "ready" });
    expect(positionRisk(p, null)).toEqual({ price: null, pnl_usd: null, pnl_pct: null, progress_pct: null, house_money: "armed" });
    expect(positionRisk({ side: "short", qty: 1, avg_entry: 100 }, 90).pnl_usd).toBe(10);
  });
  it("builds and filters the trade feed and strategy stats", async () => {
    const { buildTradeEvents, filterEvents, strategyStats } = await import("@/lib/hub");
    const trades = [
      { id: "a", symbol: "SPY", strategy: "ORB", outcome: "win", pnl: 20, entry_price: 600, exit_price: 602, opened_at: "2026-12-22T14:40:00Z", closed_at: "2026-12-22T15:10:00Z" },
      { id: "b", symbol: "QQQ", strategy: "VWAP Reclaim", outcome: "loss", pnl: -8, opened_at: "2026-12-22T15:00:00Z", closed_at: "2026-12-22T15:30:00Z" },
      { id: "c", symbol: "NVDA", strategy: "ORB", outcome: "open", opened_at: "2026-12-22T16:00:00Z" },
    ];
    const ev = buildTradeEvents(trades);
    expect(ev.map((e) => e.key)).toEqual(["c:in", "b:out", "a:out", "b:in", "a:in"]);
    expect(filterEvents(ev, "wins").map((e) => e.key)).toEqual(["a:out", "a:in"]);
    expect(filterEvents(ev, "open").map((e) => e.symbol)).toEqual(["NVDA"]);
    expect(filterEvents(ev, "all", "VWAP Reclaim")).toHaveLength(2);
    expect(strategyStats(trades)).toEqual([
      { strategy: "ORB", trades: 1, wins: 1, net_pnl: 20, win_rate_pct: 100 },
      { strategy: "VWAP Reclaim", trades: 1, wins: 0, net_pnl: -8, win_rate_pct: 0 },
    ]);
  });
});
