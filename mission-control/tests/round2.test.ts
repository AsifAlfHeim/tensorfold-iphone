import { beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
let respond: (text: string, values: unknown[]) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    return Promise.resolve(respond(text, values));
  },
}));

const KEY = "ingest-key";
const req = (url: string, auth = `Bearer ${KEY}`) => new Request(`https://alena.example.com${url}`, { headers: { authorization: auth } });
beforeEach(() => { calls.length = 0; respond = () => []; process.env.INGEST_API_KEY = KEY; delete process.env.INGEST_HMAC_SECRET; });

import * as P from "@/lib/optionsPayoff";
import { parseLeg, parseOptionFields, normalizePositionRow } from "@/lib/options";
import { computePreservationLadder, maxRiskPerTrade, tierFor } from "@/lib/preservationLadder";
import { alignSeries, buildScorecard, buildScorecardRows, tradeStats } from "@/lib/scorecard";

const L = (strike: number, option_type: "call" | "put", side: "buy" | "sell", entry_price: number, qty = 1): P.PayoffLeg => ({ strike, option_type, side, qty, entry_price });

describe("IV ingest", () => {
  it("defaults iv to null and accepts iv / implied_volatility (decimal or percent)", () => {
    const base = { strike: 600, expiry: "2026-12-31", option_type: "call", side: "buy" };
    expect((parseLeg(base, 0) as any).iv).toBeNull();
    expect((parseLeg({ ...base, iv: 0.18 }, 0) as any).iv).toBe(0.18);
    expect((parseLeg({ ...base, implied_volatility: 25 }, 0) as any).iv).toBe(0.25);
    expect(parseLeg({ ...base, iv: "x" }, 0)).toMatch(/iv/);
    const o = parseOptionFields({ legs: [base] }) as any;
    expect(o.iv).toBeNull();
    expect((parseOptionFields({ legs: [base], iv: 0.3 }) as any).iv).toBe(0.3);
    expect((normalizePositionRow({ legs: [{ ...base, iv: "0.2" }] }) as any).legs[0].iv).toBe(0.2);
  });
});

describe("Black-Scholes", () => {
  it("normal CDF matches known values", () => {
    expect(P.normCdf(0)).toBeCloseTo(0.5, 6);
    expect(P.normCdf(1.96)).toBeCloseTo(0.975, 3);
    expect(P.normCdf(-1)).toBeCloseTo(0.158655, 5);
  });
  it("prices calls/puts and satisfies put-call parity", () => {
    const c = P.blackScholes("call", 100, 100, 1, 0.2, 0.05), p = P.blackScholes("put", 100, 100, 1, 0.2, 0.05);
    expect(c).toBeCloseTo(10.4506, 3);
    expect(p).toBeCloseTo(5.5735, 3);
    expect(c - p).toBeCloseTo(100 - 100 * Math.exp(-0.05), 4);
    expect(P.blackScholes("call", 110, 100, 0, 0.2)).toBe(10);
    expect(P.defaultIv(null)).toBe(0.2);
    expect(P.defaultIv(16)).toBe(0.16);
  });
});

describe("payoff engine", () => {
  it("single long call: breakeven, unlimited profit, defined loss", () => {
    const a = P.analyzeStrategy([L(100, "call", "buy", 2)], { spot: 100, dte: 5 });
    expect(a.breakevens).toEqual([102]);
    expect(a.maxProfit).toBeNull();
    expect(a.maxLoss).toBe(-200);
    expect(a.riskRewardRatio).toBeNull();
    expect(a.points[0]).toHaveProperty("currentPnl");
  });
  it("long put", () => {
    const a = P.analyzeStrategy([L(100, "put", "buy", 3)], { spot: 100 });
    expect(a.breakevens).toEqual([97]);
    expect(a.maxProfit).toBe(9700);
    expect(a.maxLoss).toBe(-300);
  });
  it("bull put credit spread", () => {
    const a = P.analyzeStrategy([L(590, "put", "sell", 2.5), L(585, "put", "buy", 1)], { spot: 600 });
    expect(a.netCost).toBe(-150);
    expect(a.maxProfit).toBe(150);
    expect(a.maxLoss).toBe(-350);
    expect(a.breakevens).toEqual([588.5]);
    expect(a.riskRewardRatio).toBeCloseTo(0.43, 2);
  });
  it("bear call credit spread", () => {
    const a = P.analyzeStrategy([L(610, "call", "sell", 2), L(615, "call", "buy", 0.8)], { spot: 600 });
    expect(a.maxProfit).toBe(120);
    expect(a.maxLoss).toBe(-380);
    expect(a.breakevens).toEqual([611.2]);
  });
  it("bull call debit spread", () => {
    const a = P.analyzeStrategy([L(600, "call", "buy", 4), L(605, "call", "sell", 2)], { spot: 600 });
    expect(a.maxProfit).toBe(300);
    expect(a.maxLoss).toBe(-200);
    expect(a.breakevens).toEqual([602]);
    expect(a.riskRewardRatio).toBe(1.5);
  });
  it("iron condor has two breakevens", () => {
    const a = P.analyzeStrategy([L(575, "put", "buy", 0.5), L(580, "put", "sell", 1.2), L(620, "call", "sell", 1.1), L(625, "call", "buy", 0.4)], { spot: 600 });
    expect(a.maxProfit).toBe(140);
    expect(a.maxLoss).toBe(-360);
    expect(a.breakevens).toEqual([578.6, 621.4]);
  });
  it("falls back to net_debit_credit when leg entries missing", () => {
    const legs = P.legsFromPosition({ legs: [{ strike: "590", option_type: "put", side: "sell", qty: 2 }, { strike: 585, option_type: "put", side: "buy", qty: 2 }] });
    expect(P.netCost(legs, 1.5, "credit")).toBe(-300);
    expect(P.analyzeStrategy(legs, { net: 1.5, netType: "credit" }).maxProfit).toBe(300);
  });
  it("heatmap converges to expiration and normalizes heat", () => {
    const legs = [L(600, "call", "buy", 4), L(605, "call", "sell", 2)];
    const h = P.timeDecayHeatmap(legs, { spot: 600, dte: 10, rows: 5, range: [590, 610] });
    expect(h.columns.map((c) => c.label)).toEqual(["Now", "Mid", "Exp"]);
    expect(h.rows).toHaveLength(5);
    expect(h.rows[0].price).toBe(610);
    expect(h.rows[0].cells[2].pnl).toBe(300);
    expect(h.rows[4].cells[2].pnl).toBe(-200);
    for (const r of h.rows) for (const c of r.cells) expect(Math.abs(c.heat)).toBeLessThanOrEqual(1);
    expect(P.timeDecayHeatmap(legs, { dte: 0 }).columns[2].label).toBe("Close");
  });
});

describe("3:20 PM ET flat countdown", () => {
  it("counts during RTH, flags after 3:20, closed otherwise", () => {
    expect(P.flatCloseoutCountdown(new Date("2026-12-28T15:00:00Z")).label).toBe("5h 20m 00s to 3:20 PM ET flat"); // Mon 10:00 ET
    expect(P.flatCloseoutCountdown(new Date("2026-12-28T20:30:00Z")).flat).toBe(true); // 3:30 ET
    expect(P.flatCloseoutCountdown(new Date("2026-12-28T13:00:00Z")).label).toBe(P.MARKET_CLOSED_LABEL); // 8:00 ET
    expect(P.flatCloseoutCountdown(new Date("2026-12-27T16:00:00Z")).rth).toBe(false); // Sunday
    expect(P.flatCloseoutCountdown(new Date("2026-07-06T14:00:00Z")).seconds).toBe(5 * 3600 + 20 * 60); // EDT 10:00
  });
  it("what-if presets anchor to live prices", () => {
    const ps = P.whatIfPresets(600, 520, 18, { now: new Date("2026-12-28T15:00:00Z") });
    expect(ps.map((p) => p.name)).toEqual(["SPY Bull Put Credit Spread", "SPY Call Debit Spread", "QQQ 0DTE Long Call", "SPY Iron Condor", "QQQ Bull Put Credit Spread"]);
    expect(ps[0].net_type).toBe("credit");
    expect(ps[1].net_type).toBe("debit");
    expect(ps[2].legs[0].strike).toBeGreaterThanOrEqual(520);
    expect(ps[2].legs[0].entry_price! * 100).toBeLessThanOrEqual(60); // long call steps OTM to fit the risk budget
    expect(ps[3].legs).toHaveLength(4);
    expect(ps[0].iv).toBe(0.18);
  });
});

describe("preservation ladder", () => {
  it("tiers and max risk", () => {
    expect(tierFor(999.99)).toBe(0); expect(tierFor(1000)).toBe(1); expect(tierFor(4999.99)).toBe(1); expect(tierFor(5000)).toBe(2);
    expect(maxRiskPerTrade(254.08)).toMatchObject({ pct: 25, usd: 63.52 });
    expect(maxRiskPerTrade(2000)).toMatchObject({ pct: 10, usd: 200 });
    expect(maxRiskPerTrade(10000)).toMatchObject({ pct: 5, minPct: 2, usd: 500, minUsd: 200 });
  });
  it("guardrails + milestones; null when unsynced", () => {
    expect(computePreservationLadder(null)).toBeNull();
    const l = computePreservationLadder({ total_equity: 254.08, day_realized_pnl: -20, day_unrealized_pnl: 5, daily_trades_count: 1, daily_trades_limit: 2, daily_loss_cap_pct: 24 })!;
    expect(l.guardrail.dailyLossCapUsd).toBe(67.27); // 25% of session-open equity (254.08 + 15); stored 24% is the retired default
    expect(l.guardrail.usedRiskUsd).toBe(15);
    expect(l.guardrail.trades).toMatchObject({ count: 1, limit: 2, remaining: 1 });
    expect(l.ladder.activeTier).toBe(0);
    expect(l.ladder.distanceToNext).toBe(745.92);
    expect(l.ladder.milestones.map((m) => m.value)).toEqual([0, 254.08, 1000, 5000]);
    expect(computePreservationLadder({ total_equity: 6000 })!.ladder.nextMilestone).toBeNull();
  });
});

describe("scorecard", () => {
  const strategies = [{ name: "ORB", rating: 4, weight_pct: 60, active: true }, { name: "VWAP Reclaim", rating: "3", weight_pct: "40", active: true }];
  it("zero trades => null metrics and 0 P&L, never fabricated", () => {
    const rows = buildScorecardRows(strategies, []);
    expect(rows).toHaveLength(2);
    expect(rows[0]).toMatchObject({ name: "ORB", rating: 4, weightPct: 60, tradeCount: 0, wins: 0, losses: 0, winRate: null, profitFactor: null, avgWin: null, avgLoss: null, totalPnl: 0 });
    expect(rows[1].weightPct).toBe(40);
    const sc = buildScorecard({ strategies, trades: [], history: [], shadowTrades: [], shadowBoard: [] });
    expect(sc.totals.live.totalPnl).toBe(0);
    expect(sc.comparison.aligned).toEqual([]);
  });
  it("computes win rate, profit factor, averages from real closed trades", () => {
    const t = (pnl: number | null, closed = true, strategy = "ORB") => ({ strategy, pnl, closed_at: closed ? "2026-12-01T15:00:00Z" : null });
    const rows = buildScorecardRows(strategies, [t(100), t(50), t(-40), t(20, false), t(-10, true, "Other")]);
    expect(rows[0]).toMatchObject({ tradeCount: 3, wins: 2, losses: 1, winRate: 66.67, profitFactor: 3.75, avgWin: 75, avgLoss: -40, totalPnl: 110 });
    expect(rows.find((r) => r.name === "Other")).toMatchObject({ status: "unlisted", tradeCount: 1 });
    expect(tradeStats([10, 20]).profitFactor).toBeNull();
  });
  it("aligns live and shadow SPY/QQQ curves with $ and %", () => {
    const sc = buildScorecard({
      strategies, trades: [],
      history: [{ recorded_at: "2026-12-01T14:00:00Z", total_equity: "250" }, { recorded_at: "2026-12-02T14:00:00Z", total_equity: "275" }],
      shadowTrades: [{ strategy_id: "orb:spy", symbol: "SPY", pnl: "5", closed_at: "2026-12-01T18:00:00Z" }, { strategy_id: "x:vix", symbol: "VIX", pnl: 99, closed_at: "2026-12-01T18:00:00Z" },
        { strategy_id: "ema:qqq", symbol: "QQQ", pnl: -2.5, closed_at: "2026-12-02T18:00:00Z" }],
      shadowBoard: [{ id: "orb:spy", name: "ORB SPY", trades: 1, pnl: 5, win_rate: 1 }, { id: "a:vix", name: "VIX", trades: 1 }],
    });
    expect(sc.comparison.series.live.map((p) => p.normalizedPct)).toEqual([0, 10]);
    expect(sc.comparison.series.shadowSpy[0]).toMatchObject({ equity: 255, normalizedPct: 2 });
    expect(sc.comparison.series.shadowQqq[0]).toMatchObject({ equity: 247.5, normalizedPct: -1 });
    expect(sc.comparison.aligned).toHaveLength(4);
    expect(sc.comparison.aligned[0].shadowSpy).toBeNull();
    expect(sc.comparison.aligned[3].live).toEqual({ equity: 275, normalizedPct: 10 });
    expect(sc.shadow).toHaveLength(1);
    expect(sc.totals.shadow.tradeCount).toBe(2);
    expect(alignSeries({}).length).toBe(0);
  });
});

describe("GET /api/strategies/scorecard", () => {
  it("rejects unauthenticated reads", async () => {
    const { GET } = await import("@/app/api/strategies/scorecard/route");
    expect((await GET(req("/api/strategies/scorecard", "Bearer wrong"))).status).toBe(401);
  });
  it("returns clean zero metrics with empty portfolio_trades", async () => {
    respond = (text) => (/FROM portfolio_strategies/.test(text) ? [{ name: "ORB", rating: 5, weight_pct: 100, active: true }] : []);
    const { GET } = await import("@/app/api/strategies/scorecard/route");
    const res = await GET(req("/api/strategies/scorecard"));
    expect(res.status).toBe(200);
    const j = await res.json();
    expect(j.rows[0]).toMatchObject({ name: "ORB", rating: 5, weightPct: 100, tradeCount: 0, winRate: null, profitFactor: null, totalPnl: 0 });
    expect(j.comparison.aligned).toEqual([]);
    expect(calls.some((c) => /FROM shadow_trades/.test(c.text))).toBe(true);
    expect(calls.some((c) => /FROM portfolio_history/.test(c.text))).toBe(true);
  });
});
