import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
let router: (text: string) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    return Promise.resolve(router(text));
  },
}));
const apnsMock = vi.fn(async (_i: unknown) => ({ configured: true, sent: 1, failed: 0, devices: 1, pruned: 0 }));
vi.mock("@/lib/apns", async (orig) => ({ ...(await orig<typeof import("@/lib/apns")>()), sendApnsAlert: (i: unknown) => apnsMock(i) }));
const fwd = vi.fn(async (_e: string, _d?: unknown) => ({ ok: true, status: 200, mode: "bearer" as const }));
vi.mock("@/lib/forward", () => ({ forwardToGrok: (e: string, d?: unknown) => fwd(e, d) }));

import { isUsMarketHours, shouldForwardToGrok } from "@/lib/marketHours";
import { buildPredictionScorecard, computeRiskMeters } from "@/lib/portfolio";

const KEY = "ingest-key";
const post = (body: unknown) => new Request("https://alena.example.com/api", {
  method: "POST", headers: { authorization: `Bearer ${KEY}`, "content-type": "application/json" }, body: JSON.stringify(body),
});
const get = () => new Request("https://alena.example.com/api/portfolio", { headers: { authorization: `Bearer ${KEY}` } });

beforeEach(() => {
  calls.length = 0; router = () => []; apnsMock.mockClear(); fwd.mockClear();
  process.env.INGEST_API_KEY = KEY;
  delete process.env.INGEST_HMAC_SECRET;
});
afterEach(() => { vi.useRealTimers(); });

// December 2026 => EST (UTC-5)
const ET = (iso: string) => new Date(`${iso}-05:00`);
describe("US market-hours gate", () => {
  it.each([
    ["Sat", "2026-12-26T12:00:00", false], ["Sun", "2026-12-27T12:00:00", false],
    ["Mon 9:24", "2026-12-28T09:24:00", false], ["Mon 9:25", "2026-12-28T09:25:00", true],
    ["Wed 12:00", "2026-12-30T12:00:00", true], ["Fri 15:30", "2027-01-08T15:30:59", true],
    ["New Year", "2027-01-01T15:30:00", false], ["Christmas", "2026-12-25T12:00:00", false],
    ["early last minute", "2026-11-27T12:30:59", true], ["early cutoff", "2026-11-27T12:31:00", false],
    ["Fri 15:31", "2027-01-08T15:31:00", false],
  ])("%s", (_l, iso, open) => {
    expect(isUsMarketHours(ET(iso))).toBe(open);
    expect(shouldForwardToGrok("stop_loss", ET(iso))).toEqual({
      allowed: open, reason: open ? "us_market_hours" : "outside_us_market_hours" });
  });
  it("handles DST (July = EDT)", () => {
    expect(isUsMarketHours(new Date("2026-07-15T13:25:00Z"))).toBe(true);
    expect(isUsMarketHours(new Date("2026-07-15T13:24:00Z"))).toBe(false);
  });
  it("test events bypass any time", () => {
    for (const iso of ["2026-12-26T03:00:00", "2026-12-28T09:24:00", "2026-12-30T12:00:00"])
      expect(shouldForwardToGrok("test", ET(iso))).toEqual({ allowed: true, reason: "test_bypass" });
  });
});

describe("POST /api/alerts gating", () => {
  it("off-hours: Grok skipped, APNs sent, 200 gated", async () => {
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(ET("2026-12-26T12:00:00"));
    const { POST } = await import("@/app/api/alerts/route");
    const res = await POST(post({ event_type: "stop_loss", symbol: "SPY" }));
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ ok: true, forwarded: false, gated: true, gate_reason: "outside_us_market_hours",
      webhook: { ok: true, skipped: true, reason: "outside_us_market_hours", mode: "none" }, apns: { sent: 1 } });
    expect(fwd).not.toHaveBeenCalled();
    expect(apnsMock).toHaveBeenCalledTimes(1);
  });
  it("test event bypasses off-hours", async () => {
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(ET("2026-12-26T12:00:00"));
    const { POST } = await import("@/app/api/alerts/route");
    const j = await (await POST(post({ event_type: "test" }))).json();
    expect(j).toMatchObject({ forwarded: true, gated: false, gate_reason: "test_bypass" });
    expect(fwd).toHaveBeenCalledTimes(1);
  });
  it("market hours forward normally", async () => {
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(ET("2026-12-30T12:00:00"));
    const { POST } = await import("@/app/api/alerts/route");
    const j = await (await POST(post({ event_type: "vwap_break" }))).json();
    expect(j.forwarded).toBe(true);
    expect(fwd).toHaveBeenCalledTimes(1);
  });
});

describe("POST /api/heartbeat telemetry", () => {
  it("stores dedicated columns and merges into meta (meta fallback)", async () => {
    const { POST } = await import("@/app/api/heartbeat/route");
    const res = await POST(post({ machine_id: "rogster", gaming_mode: true, cpu_pct: 41.5, gpu_pct: "88", ram_pct: 62,
      meta: { uptime_seconds: 162000, power_state: "battery", battery_pct: 77, ram_used_gb: 19.8, ram_total_gb: 32, foo: "bar" } }));
    expect(res.status).toBe(200);
    const ins = calls.find((c) => c.text.includes("INSERT INTO machine_heartbeats"))!;
    expect(ins.text).toContain("uptime_seconds");
    const v = ins.values;
    expect(v.slice(6, 10)).toEqual([41.5, 88, 62, null]);
    expect(v.slice(11, 16)).toEqual([162000, "battery", 77, 19.8, 32]);
    const meta = JSON.parse(v[10] as string);
    expect(meta).toMatchObject({ foo: "bar", cpu_pct: 41.5, gpu_pct: 88, uptime_seconds: 162000, battery_pct: 77 });
    expect(meta).not.toHaveProperty("temp_c");
  });
});

describe("portfolio helpers", () => {
  const acct = { account_mask: "••••0642", total_equity: 254.09, cash: 120, buying_power: 120, day_realized_pnl: -10,
    day_unrealized_pnl: -5.25, open_positions_count: 1, daily_trades_count: 1, daily_trades_limit: 2,
    max_risk_per_trade_pct: 25, daily_loss_cap_pct: 24 };
  it("risk meters for $254.09", () => {
    const k = computeRiskMeters(acct);
    expect(k.max_risk_per_trade).toEqual({ pct: 25, usd: 63.52 });
    expect(k.daily_loss_cap).toMatchObject({ pct: 25, cap_usd: 67.33, drawdown_usd: 15.25, used_pct: 22.65, breached: false });
    expect(k.daily_trades).toMatchObject({ count: 1, limit: 2, remaining: 1, exhausted: false });
    expect(k.ladder).toMatchObject({ current_tier: 0, next_milestone: 1000, progress_to_next_pct: 25.41 });
    expect(k.ladder.steps.map((s) => s.progress_pct)).toEqual([25.41, 5.08]);
  });
  it("scorecard never fabricates grades", () => {
    const sc = buildPredictionScorecard([
      { id: 1, symbol: "NVDA", headline: "a", predicted_move_pct: 3 },
      { id: 2, symbol: "TSLA", headline: "b", predicted_move_pct: -2, meta: { actual_move_pct: -3.5 } },
      { id: 3, symbol: "AAPL", headline: "c", predicted_move_pct: 1, actual_move_pct: -1 },
    ]);
    expect(sc.rows[0]).toMatchObject({ status: "pending", label: "Pending market data", direction_hit: null, error_pct: null });
    expect(sc.rows[1]).toMatchObject({ status: "graded", direction_hit: true, error_pct: 1.5 });
    expect(sc.rows[2]).toMatchObject({ status: "graded", direction_hit: false, label: "Miss" });
    expect(sc.summary).toMatchObject({ graded: 2, pending: 1, hits: 1, hit_rate_pct: 50 });
  });
});

describe("/api/portfolio", () => {
  it("GET unsynced: no fake numbers", async () => {
    const { GET } = await import("@/app/api/portfolio/route");
    const j = await (await GET(get())).json();
    expect(j).toMatchObject({ synced: false, account: null, risk: null, trades: [], strategies: [] });
    expect(j.real_vs_shadow.real).toMatchObject({ closed_trades: 0, win_rate_pct: null, day_realized_pnl: null });
    expect(j.prediction_scorecard.summary.hit_rate_pct).toBeNull();
  });
  it("GET requires auth", async () => {
    const { GET } = await import("@/app/api/portfolio/route");
    expect((await GET(new Request("https://x/api/portfolio"))).status).toBe(401);
  });
  it("POST validates before writing", async () => {
    const { POST } = await import("@/app/api/portfolio/route");
    expect((await POST(post({}))).status).toBe(400);
    const r = await POST(post({ account_mask: "••••0642", total_equity: "abc", cash: 1, buying_power: 1 }));
    expect(r.status).toBe(400);
    expect((await r.json()).error).toContain("total_equity");
    expect((await POST(post({ trades: [{ symbol: "SPY", outcome: "maybe" }] }))).status).toBe(400);
    expect((await POST(post({ strategies: [{ name: "ORB", rating: 9 }] }))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });
  it("POST snapshot + trades + strategies (replace)", async () => {
    router = (t) => (t.includes("INSERT INTO portfolio_snapshots") ? [{ id: 7 }] : []);
    const { POST } = await import("@/app/api/portfolio/route");
    const j = await (await POST(post({
      account_mask: "••••0642", total_equity: 254.09, cash: 100, buying_power: 100,
      trade: { symbol: "nvda", strategy: "ORB", pnl: 12.5, outcome: "win", closed_at: "2026-12-23T16:00:00Z" },
      strategies: [{ name: "ORB", rating: 4, weight_pct: 60 }], replace_strategies: true,
    }))).json();
    expect(j).toMatchObject({ ok: true, snapshot: true, snapshot_id: 7, trades_upserted: 1, strategies_upserted: 1 });
    expect(typeof j.trade_ids[0]).toBe("string");
    const snap = calls.find((c) => c.text.includes("INSERT INTO portfolio_snapshots"))!;
    expect(snap.values.slice(0, 11)).toEqual(["••••0642", 254.09, 100, 100, 0, 0, 0, 0, 2, 25, 24]);
    const tr = calls.find((c) => c.text.includes("INSERT INTO portfolio_trades"))!;
    expect(tr.text).toContain("ON CONFLICT (id) DO UPDATE");
    expect(tr.values[1]).toBe("NVDA");
    const del = calls.findIndex((c) => c.text.includes("DELETE FROM portfolio_strategies"));
    const ins = calls.findIndex((c) => c.text.includes("INSERT INTO portfolio_strategies"));
    expect(del).toBeGreaterThan(-1); expect(del).toBeLessThan(ins);
    expect(calls[del].values[0]).toEqual(["ORB"]);
  });
  it("GET synced: account, risk, trades, catalog, real vs shadow, scorecard", async () => {
    // Same session as the snapshot (12:00 ET), so its day figures are today's.
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(ET("2026-12-23T12:05:00"));
    router = (t) => {
      if (t.includes("FROM portfolio_snapshots")) return [{ account_mask: "••••0642", total_equity: "254.09", cash: "100.00",
        buying_power: "100.00", day_realized_pnl: "12.50", day_unrealized_pnl: "-3.00", open_positions_count: 1,
        daily_trades_count: 1, daily_trades_limit: 2, max_risk_per_trade_pct: 25, daily_loss_cap_pct: 24, updated_at: "2026-12-23T17:00:00Z" }];
      if (t.includes("FROM portfolio_trades")) return [
        { id: "t1", symbol: "NVDA", pnl: "12.50", outcome: "win", closed_at: "2026-12-23T16:00:00Z" },
        { id: "t2", symbol: "SPY", pnl: "-4.00", outcome: "loss", closed_at: "2026-12-22T16:00:00Z" },
        { id: "t3", symbol: "AMD", pnl: null, outcome: "open", closed_at: null }];
      if (t.includes("FROM portfolio_strategies")) return [{ name: "ORB", rating: 4, weight_pct: 60, active: true }];
      if (t.includes("shadow_strategies")) return [{ id: "s1", name: "VWAP", trades: 3, pnl: 20, win_rate: 0.66 },
        { id: "s2", name: "Gap", trades: 2, pnl: -5, win_rate: 0.5 }];
      if (t.includes("FROM news_catalysts")) return [{ id: 1, symbol: "NVDA", headline: "h", predicted_move_pct: 2, scored_by: "deepseek" }];
      return [];
    };
    const { GET } = await import("@/app/api/portfolio/route");
    const j = await (await GET(get())).json();
    expect(j.synced).toBe(true);
    expect(j.account).toMatchObject({ account_mask: "••••0642", total_equity: 254.09 });
    expect(j.risk.max_risk_per_trade.usd).toBe(63.52);
    expect(j.trades).toHaveLength(3);
    expect(j.strategies[0]).toMatchObject({ name: "ORB", rating: 4, weight_pct: 60 });
    expect(j.real_vs_shadow.real).toMatchObject({ closed_trades: 2, closed_pnl: 8.5, win_rate_pct: 50, day_realized_pnl: 12.5 });
    expect(j.real_vs_shadow.shadow).toMatchObject({ strategies: 2, closed_trades: 5, total_pnl: 15 });
    expect(j.real_vs_shadow.delta_pnl).toBe(-6.5);
    expect(j.prediction_scorecard.rows[0]).toMatchObject({ status: "pending", label: "Pending market data" });
    // Next morning before the open the same snapshot's day figures are reset; closed-trade history is not.
    vi.setSystemTime(ET("2026-12-24T08:00:00"));
    const next = await (await GET(get())).json();
    expect(next.real_vs_shadow.real).toMatchObject({ closed_trades: 2, closed_pnl: 8.5, day_realized_pnl: 0, day_unrealized_pnl: 0 });
  });
});
