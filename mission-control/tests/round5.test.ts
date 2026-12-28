import { beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
const ddl: string[] = [];
let respond: (text: string, values: unknown[]) => unknown[] = () => [];
let withQuery = false;
vi.mock("@/lib/db", () => ({
  sql: () => {
    const fn = (strings: TemplateStringsArray, ...values: unknown[]) => {
      const text = strings.join("?");
      calls.push({ text, values });
      return Promise.resolve(respond(text, values));
    };
    return withQuery ? Object.assign(fn, { query: async (s: string) => { ddl.push(s); return []; } }) : fn;
  },
}));
vi.mock("@/lib/apns", () => ({ sendApnsAlert: async () => null }));
vi.mock("@/lib/forward", () => ({ forwardToGrok: async () => null }));

import { makeSession, signBody } from "@/lib/auth";
import { computePositionGreeks, bsGreeks, analyzeStrategy, type PayoffLeg } from "@/lib/optionsPayoff";
import { computeConfluence, gradeFor } from "@/lib/confluence";
import { aggregateAnalyticsBreakdown, dayTypeBucket, timeBucket } from "@/lib/analyticsBreakdown";
import { dueWindows, evaluateNewsOutcome, summarizeAccuracy } from "@/lib/newsAccuracy";
import { parseFeedbackCreate } from "@/lib/feedback";
import { _resetChainCache, buildRow, loadOptionsChain, parseYahooOptions, syntheticChain } from "@/lib/optionsChain";
import { NEWS_ACCURACY_DDL, TRADE_FEEDBACK_DDL, _resetMigrations, ensureFeedbackSchema, ensureNewsAccuracySchema } from "@/lib/migrate";
import * as breakdown from "@/app/api/analytics/breakdown/route";
import * as accuracy from "@/app/api/news/accuracy/route";
import * as catalysts from "@/app/api/catalysts/route";
import * as feedback from "@/app/api/feedback/route";
import * as chain from "@/app/api/options/chain/route";

const KEY = "ingest-key";
const BEARER = { authorization: `Bearer ${KEY}` };
const req = (url: string, method = "GET", body?: unknown, headers: Record<string, string> = BEARER) =>
  new Request(`https://alena.example.com${url}`, { method, headers: { "content-type": "application/json", ...headers },
    body: body === undefined ? undefined : JSON.stringify(body) });
const cookie = () => ({ cookie: `mc_session=${makeSession()}` });
const find = (re: RegExp) => calls.filter((c) => re.test(c.text));

beforeEach(() => {
  calls.length = 0; ddl.length = 0; respond = () => []; withQuery = false; _resetMigrations(); _resetChainCache();
  process.env.INGEST_API_KEY = KEY; process.env.SESSION_SECRET = "sess"; process.env.INGEST_HMAC_SECRET = "hsec";
  vi.unstubAllGlobals();
});

describe("migrations", () => {
  it("defines all 9 accuracy columns and the feedback table idempotently", async () => {
    expect(NEWS_ACCURACY_DDL).toHaveLength(9);
    for (const c of ["price_at_alert", "price_15m", "price_60m", "move_15m_pct", "move_60m_pct", "outcome_15m", "outcome_60m", "evaluated_15m_at", "evaluated_60m_at"])
      expect(NEWS_ACCURACY_DDL.join("\n")).toMatch(new RegExp(`ADD COLUMN IF NOT EXISTS ${c} `));
    const fb = TRADE_FEEDBACK_DDL.join("\n");
    expect(fb).toMatch(/CREATE TABLE IF NOT EXISTS trade_feedback/);
    expect(fb).toMatch(/CHECK \(target_type IN \('trade','decision','brief'\)\)/);
    expect(fb).toMatch(/\(unread, created_at DESC\)/);
    expect(fb).toMatch(/\(target_type, target_id\)/);
    expect(fb).not.toMatch(/DROP|TRUNCATE|DELETE/i);
    expect(await ensureNewsAccuracySchema()).toBe(false);
    withQuery = true; _resetMigrations();
    expect(await ensureFeedbackSchema()).toBe(true);
    expect(ddl).toHaveLength(3);
  });
});

describe("Greeks & hourly theta", () => {
  const call = (side: "buy" | "sell", strike = 100, qty = 1): PayoffLeg => ({ strike, option_type: "call", side, qty, entry_price: 2 });
  it("long ATM call: positive delta/gamma/vega, theta against", () => {
    const g = computePositionGreeks([call("buy")], 100, 0.2, 7);
    expect(g.delta).toBeGreaterThan(45); expect(g.delta).toBeLessThan(60);
    expect(g.gamma).toBeGreaterThan(0); expect(g.vega).toBeGreaterThan(0);
    expect(g.thetaPerDay).toBeLessThan(0);
    expect(g.thetaPerHour).toBeCloseTo(g.thetaPerDay / 24, 1) // one calendar hour of decay;
    expect(g.thetaDirection).toBe("against");
    expect(g).toMatchObject({ ivUsed: 0.2, dteDays: 7 });
  });
  it("short call flips sign and theta is for; qty scales", () => {
    const l = computePositionGreeks([call("buy")], 100, 0.2, 7), s = computePositionGreeks([call("sell", 100, 2)], 100, 0.2, 7);
    expect(s.delta).toBeCloseTo(-2 * l.delta, 0);
    expect(s.thetaDirection).toBe("for");
    expect(s.thetaPerDay).toBeGreaterThan(0);
  });
  it("matched spread nets to neutral and put delta is negative", () => {
    const g = computePositionGreeks([call("buy"), call("sell")], 100, 0.2, 7);
    expect(g.thetaDirection).toBe("neutral"); expect(g.delta).toBe(0);
    expect(bsGreeks("put", 100, 100, 0.1, 0.2).delta).toBeLessThan(0);
    expect(computePositionGreeks([], 100)).toMatchObject({ delta: 0, thetaDirection: "neutral", ivUsed: 0.2 });
  });
  it("existing exports unchanged", () => {
    expect(analyzeStrategy([call("buy")], { spot: 100, dte: 7 }).maxProfit).toBeNull();
  });
});

describe("confluence", () => {
  it("scores a fully aligned bullish setup A+", () => {
    const r = computeConfluence({ price: 101, vwap: 100, orbHigh: 100.5, orbLow: 99, ema9: 100.8, ema20: 100.2, rvol: 2.2, vix: 16, newsScore: 0.9 });
    expect(r.score).toBeGreaterThanOrEqual(90); expect(r.grade).toBe("A+"); expect(r.bias).toBe("bullish");
    expect(r.factors.map((f) => f.maxPoints)).toEqual([20, 20, 20, 15, 15, 10]);
  });
  it("bearish setup and conflicts", () => {
    const r = computeConfluence({ price: 99, vwap: 100, orbHigh: 101, orbLow: 99.5, ema9: 99.5, ema20: 100, rvol: 1.5, vix: 22, newsScore: 0.8 });
    expect(r.bias).toBe("bearish");
    expect(r.factors.find((f) => f.id === "news")!.points).toBe(4);
  });
  it("handles all nulls / empty input", () => {
    const r = computeConfluence({});
    expect(r).toMatchObject({ score: 0, grade: "C", bias: "neutral" });
    expect(computeConfluence(null as any).factors).toHaveLength(6);
    expect([95, 85, 75, 65, 10].map(gradeFor)).toEqual(["A+", "A", "B+", "B", "C"]);
    expect(computeConfluence({ price: 1, vwap: 1 })).toEqual(computeConfluence({ price: 1, vwap: 1 }));
  });
});

describe("analytics breakdown", () => {
  it("buckets ET times and day types", () => {
    expect(timeBucket("2026-12-22T15:00:00Z")).toBe("open_drive"); // 10:00 ET
    expect(timeBucket("2026-12-22T17:00:00Z")).toBe("midday");
    expect(timeBucket("2026-12-22T20:10:00Z")).toBe("power_hour");
    expect(timeBucket("2026-12-22T20:30:00Z")).toBe("other"); // 15:30
    expect(timeBucket("2026-07-14T13:45:00Z")).toBe("open_drive"); // EDT
    expect(timeBucket(null)).toBe("other");
    expect(dayTypeBucket("Calm/Range")).toBe("calm_range");
    expect(dayTypeBucket("Trend/Catalyst")).toBe("trend_catalyst");
    expect(dayTypeBucket("Mixed")).toBe("unclassified");
  });
  it("aggregates closed trades only with brief/decision enrichment", () => {
    const trades = [
      { id: "t1", pnl: 100, outcome: "win", day_type: "Trend/Catalyst", opened_at: "2026-12-22T15:00:00Z", closed_at: "2026-12-22T15:30:00Z" },
      { id: "t2", pnl: -50, outcome: "loss", day_type: null, opened_at: "2026-12-22T17:00:00Z", closed_at: "2026-12-22T17:30:00Z" },
      { id: "t3", pnl: 20, outcome: null, day_type: null, opened_at: "2026-12-23T15:00:00Z", closed_at: "2026-12-23T16:00:00Z" },
      { id: "t4", pnl: 999, outcome: "open", opened_at: "2026-12-23T15:00:00Z" },
      { id: "t5", pnl: 0, outcome: "breakeven", opened_at: "2026-12-25T03:00:00Z", closed_at: "2026-12-25T03:10:00Z" },
    ];
    const out = aggregateAnalyticsBreakdown(trades, [{ brief_date: "2026-12-23", type: "pre_market", regime: "Calm/Range" }], [{ trade_id: "t2", day_type: "calm range" }]);
    expect(out.total_closed_trades).toBe(4);
    const od = out.by_time_of_day.find((b) => b.key === "open_drive")!;
    expect(od).toMatchObject({ label: "9:30–11:00 ET", trade_count: 2, wins: 2, losses: 0, win_rate: 100, net_pnl: 120, avg_pnl: 60 });
    const calm = out.by_day_type.find((b) => b.key === "calm_range")!;
    expect(calm).toMatchObject({ trade_count: 2, wins: 1, losses: 1, win_rate: 50, net_pnl: -30 });
    expect(out.by_day_type.find((b) => b.key === "unclassified")).toMatchObject({ trade_count: 1, win_rate: null });
    expect(out.by_time_of_day.map((b) => b.key)).toEqual(["open_drive", "midday", "power_hour", "other"]);
    expect(aggregateAnalyticsBreakdown([], []).total_closed_trades).toBe(0);
  });
  it("route requires auth and returns buckets", async () => {
    expect((await breakdown.GET(req("/api/analytics/breakdown", "GET", undefined, {}))).status).toBe(401);
    respond = (t) => (/FROM portfolio_trades/.test(t) ? [{ id: "a", pnl: "10", outcome: "win", opened_at: "2026-12-22T15:00:00Z", closed_at: "2026-12-22T15:10:00Z" }] : []);
    const j = await (await breakdown.GET(req("/api/analytics/breakdown", "GET", undefined, cookie()))).json();
    expect(j.total_closed_trades).toBe(1);
    expect(j.by_time_of_day[0].net_pnl).toBe(10);
  });
});

describe("news accuracy", () => {
  it("evaluates directional outcomes", () => {
    expect(evaluateNewsOutcome(1.5, 0.8, 100, 101)).toEqual({ movePct: 1, outcome: "hit" });
    expect(evaluateNewsOutcome(1.5, 0.8, 100, 99)).toEqual({ movePct: -1, outcome: "miss" });
    expect(evaluateNewsOutcome(null, -0.7, 100, 99.5).outcome).toBe("hit");
    expect(evaluateNewsOutcome(2, null, 100, 100.02).outcome).toBe("miss"); // flat vs directional
    expect(evaluateNewsOutcome(0, 0, 100, 100.02).outcome).toBe("hit"); // neutral & flat
    expect(evaluateNewsOutcome(0, 0, 100, 101).outcome).toBe("miss");
    expect(evaluateNewsOutcome(1, 1, null, 101)).toEqual({ movePct: null, outcome: "pending" });
  });
  it("summarizes and finds due windows", () => {
    const s = summarizeAccuracy([{ score: 0.8, outcome_15m: "hit", outcome_60m: "miss" }, { score: -0.5, outcome_15m: "miss" }, { score: null }]);
    expect(s).toEqual({ total_scored: 2, evaluated_15m: 2, hits_15m: 1, hit_rate_15m: 50, evaluated_60m: 1, hits_60m: 0, hit_rate_60m: 0 });
    const now = Date.parse("2026-12-22T16:00:00Z");
    expect(dueWindows({ symbol: "SPY", published_at: "2026-12-22T15:40:00Z" }, now)).toEqual(["15m"]);
    expect(dueWindows({ symbol: "SPY", published_at: "2026-12-22T14:00:00Z", evaluated_15m_at: "x" }, now)).toEqual(["60m"]);
    expect(dueWindows({ symbol: null, published_at: "2026-12-22T14:00:00Z" }, now)).toEqual([]);
  });
  it("GET accepts bearer and session; returns summary/pending/recent", async () => {
    expect((await accuracy.GET(req("/api/news/accuracy", "GET", undefined, {}))).status).toBe(401);
    respond = (t) => (/evaluated_15m_at IS NULL OR/.test(t) ? [{ id: 1, symbol: "SPY", published_at: new Date(Date.now() - 20 * 60000).toISOString() }]
      : /outcome_15m, outcome_60m FROM/.test(t) ? [{ score: 1, outcome_15m: "hit" }] : []);
    for (const h of [BEARER, cookie()]) {
      const j = await (await accuracy.GET(req("/api/news/accuracy", "GET", undefined, h))).json();
      expect(j.summary.hit_rate_15m).toBe(100);
      expect(j.pending[0].due_windows).toEqual(["15m"]);
      expect(j.recent).toEqual([]);
    }
  });
  it("POST requires ingest auth, validates, computes and persists", async () => {
    expect((await accuracy.POST(req("/api/news/accuracy", "POST", { catalyst_id: 1, window: "15m", actual_price: 1 }, cookie()))).status).toBe(401);
    expect((await accuracy.POST(req("/api/news/accuracy", "POST", { catalyst_id: 1, window: "5m", actual_price: 1 }))).status).toBe(400);
    expect((await accuracy.POST(req("/api/news/accuracy", "POST", { catalyst_id: 1, window: "15m", actual_price: 0 }))).status).toBe(400);
    expect((await accuracy.POST(req("/api/news/accuracy", "POST", { catalyst_id: 9, window: "15m", actual_price: 5 }))).status).toBe(404);
    respond = (t) => (/SELECT id, score/.test(t) ? [{ id: 1, score: 0.8, predicted_move_pct: 1, price_at_alert: null }] : []);
    const j = await (await accuracy.POST(req("/api/news/accuracy", "POST", { catalyst_id: 1, window: "60m", actual_price: 102, price_at_alert: 100 }))).json();
    expect(j).toMatchObject({ ok: true, move_pct: 2, outcome: "hit", price_at_alert: 100 });
    const up = find(/UPDATE news_catalysts SET[\s\S]*price_60m/)[0];
    expect(up.values).toContain(102); expect(up.values).toContain("hit");
  });
  it("catalysts GET includes accuracy_summary; POST captures price_at_alert", async () => {
    respond = (t) => (/outcome_15m, outcome_60m FROM/.test(t) ? [{ score: 1, outcome_60m: "hit" }] : /SELECT \* FROM news_catalysts/.test(t) ? [{ id: 1 }] : []);
    const j = await (await catalysts.GET(req("/api/catalysts"))).json();
    expect(j.catalysts).toEqual([{ id: 1 }]);
    expect(j.accuracy_summary.hit_rate_60m).toBe(100);
    withQuery = true; _resetMigrations(); calls.length = 0;
    respond = (t) => (/INSERT INTO news_catalysts/.test(t) ? [{ id: 5 }] : []);
    expect((await catalysts.POST(req("/api/catalysts", "POST", { headline: "SPY rips", symbol: "spy", score: 0.2 }))).status).toBe(200);
    expect(find(/INSERT INTO news_catalysts[\s\S]*price_at_alert[\s\S]*FROM market_snapshots/)).toHaveLength(1);
  });
});

describe("feedback", () => {
  it("parses and validates create payloads", () => {
    expect(parseFeedbackCreate({ target_type: "nope", target_id: "1", note: "x" }).ok).toBe(false);
    expect(parseFeedbackCreate({ target_type: "trade", note: "x" }).ok).toBe(false);
    expect(parseFeedbackCreate({ target_type: "trade", target_id: 7, note: " " }).ok).toBe(false);
    const p = parseFeedbackCreate({ target_type: "Decision", target_id: 7, note: "too early", symbol: "spy", reaction: "👎" });
    expect(p).toMatchObject({ ok: true, value: { target_type: "decision", target_id: "7", symbol: "SPY", note: "too early" } });
  });
  it("requires auth on all verbs", async () => {
    expect((await feedback.GET(req("/api/feedback", "GET", undefined, {}))).status).toBe(401);
    expect((await feedback.POST(req("/api/feedback", "POST", { target_type: "trade", target_id: "1", note: "n" }, {}))).status).toBe(401);
    expect((await feedback.PATCH(req("/api/feedback", "PATCH", { mark_all_read: true }, {}))).status).toBe(401);
    expect(calls).toHaveLength(0);
  });
  it("POST via session cookie, bearer, and HMAC", async () => {
    respond = (t, v) => (/INSERT INTO trade_feedback/.test(t) ? [{ id: v[0], target_type: v[1], target_id: v[2], symbol: v[3], reaction: v[4], note: v[5], unread: true, read_at: null, created_at: "2026-12-22T15:00:00Z" }] : []);
    const body = { target_type: "brief", target_id: "b1", note: "good call" };
    for (const h of [cookie(), BEARER, { "x-signature": signBody("hsec", JSON.stringify(body)) }]) {
      const j = await (await feedback.POST(req("/api/feedback", "POST", body, h))).json();
      expect(j.ok).toBe(true); expect(j.item).toMatchObject({ target_type: "brief", target_id: "b1", unread: true });
    }
    expect((await feedback.POST(req("/api/feedback", "POST", { target_type: "brief" }))).status).toBe(400);
  });
  it("GET filters and returns unread_count; PATCH marks read", async () => {
    respond = (t) => (/COUNT\(\*\)/.test(t) ? [{ n: 3 }] : /SELECT \* FROM trade_feedback/.test(t) ? [{ id: "f1", target_type: "trade", target_id: "t1", note: "x", unread: true, created_at: "2026-12-22T15:00:00Z" }]
      : /UPDATE trade_feedback/.test(t) ? [{ id: "f1" }, { id: "f2" }] : []);
    const j = await (await feedback.GET(req("/api/feedback?unread=true&target_type=trade&target_id=t1", "GET", undefined, cookie()))).json();
    expect(j.unread_count).toBe(3); expect(j.feedback[0].id).toBe("f1");
    expect(find(/SELECT \* FROM trade_feedback/)[0].values).toEqual([true, true, "trade", "trade", "t1", "t1"]);
    expect((await feedback.GET(req("/api/feedback?target_type=bad"))).status).toBe(400);
    expect(await (await feedback.PATCH(req("/api/feedback", "PATCH", { mark_all_read: true }))).json()).toEqual({ ok: true, updated: 2 });
    expect(await (await feedback.PATCH(req("/api/feedback", "PATCH", { id: "f1", unread: false }, cookie()))).json()).toEqual({ ok: true, updated: 2 });
    expect((await feedback.PATCH(req("/api/feedback", "PATCH", { id: "f1" }))).status).toBe(400);
  });
});

describe("options chain", () => {
  const exp = Date.parse("2027-01-15T00:00:00Z") / 1000;
  const YAHOO = { optionChain: { result: [{ quote: { regularMarketPrice: 600 }, expirationDates: [exp, exp + 7 * 86400],
    options: [{ expirationDate: exp, calls: [{ contractSymbol: "SPY270115C00600000", strike: 600, bid: 9.8, ask: 10.2, lastPrice: 10, impliedVolatility: 0.18, volume: 100, openInterest: 500, inTheMoney: false }],
      puts: [{ contractSymbol: "SPY270115P00610000", strike: 610, bid: 0, ask: 0, lastPrice: 14, impliedVolatility: 0.2 }] }] }] } };
  const now = Date.parse("2026-12-28T15:00:00Z");
  it("parses Yahoo and computes mid/spread/delta", () => {
    const c = parseYahooOptions(YAHOO, "SPY", now)!;
    expect(c).toMatchObject({ symbol: "SPY", underlying_price: 600, expiry: "2027-01-15", expirations: ["2027-01-15", "2027-01-22"], source: "yahoo" });
    expect(c.calls[0]).toMatchObject({ mid: 10, spread: 0.4, spread_pct: 4, kind: "call", open_interest: 500 });
    expect(c.calls[0].delta!).toBeGreaterThan(0.45); expect(c.calls[0].delta!).toBeLessThan(0.6);
    expect(c.puts[0]).toMatchObject({ mid: null, last: 14, spread: null, in_the_money: true }); // no two-sided quote
    expect(c.puts[0].delta!).toBeLessThan(0);
    expect(parseYahooOptions({}, "SPY")).toBeNull();
    expect(buildRow("call", { strike: null }, "2027-01-15", 600)).toBeNull();
  });
  it("synthetic grid is centered ATM", () => {
    const s = syntheticChain("SPY", 600.3, null, 0.2, now);
    expect(s.calls).toHaveLength(21); expect(s.calls[10].strike).toBe(600); expect(s.source).toBe("synthetic");
    expect(s.calls[10].mid!).toBeGreaterThan(0);
    expect(syntheticChain("X", null).calls).toEqual([]);
  });
  it("falls back query2 -> query1 -> synthetic and caches 60s", async () => {
    const f = vi.fn(async (u: string) => (u.includes("query2") ? new Response("", { status: 429 }) : new Response(JSON.stringify(YAHOO))));
    const a = await loadOptionsChain("spy", null, { fetcher: f as any, now });
    expect(a.source).toBe("yahoo"); expect(f).toHaveBeenCalledTimes(2);
    await loadOptionsChain("SPY", null, { fetcher: f as any, now: now + 30_000 });
    expect(f).toHaveBeenCalledTimes(2);
    const dead = vi.fn(async () => { throw new Error("net"); });
    const b = await loadOptionsChain("QQQ", "2027-01-15", { fetcher: dead as any, spot: 520, now });
    expect(b).toMatchObject({ source: "synthetic", expiry: "2027-01-15", underlying_price: 520 });
    expect((dead.mock.calls[0] as any)[0]).toContain("?date=");
  });
  it("route validates and never 500s", async () => {
    expect((await chain.GET(req("/api/options/chain?symbol=SPY", "GET", undefined, {}))).status).toBe(401);
    expect((await chain.GET(req("/api/options/chain?symbol=$$"))).status).toBe(400);
    expect((await chain.GET(req("/api/options/chain?symbol=SPY&expiry=bad"))).status).toBe(400);
    vi.stubGlobal("fetch", vi.fn(async () => new Response("", { status: 429 })));
    respond = () => [{ symbol: "SPY", price: "600" }, { symbol: "VIX", price: "18" }];
    const r = await chain.GET(req("/api/options/chain?symbol=spy"));
    expect(r.status).toBe(200);
    const j = await r.json();
    expect(j).toMatchObject({ symbol: "SPY", source: "synthetic", underlying_price: 600 });
    expect(j.calls[0].iv).toBe(0.18);
  });
});
