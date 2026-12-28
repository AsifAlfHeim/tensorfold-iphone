import { beforeEach, describe, expect, it, vi } from "vitest";

let calls: { text: string; values: unknown[] }[] = [];
let rows: unknown[] = [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => { calls.push({ text: strings.join("?"), values }); return Promise.resolve(rows); },
}));

import { readFileSync } from "node:fs";
import { CASHFLOWS_DDL, WEEKLY_SCORECARD_DDL } from "@/lib/migrate";
import { annotatePoints, cashflowPerformance, parseCashflowInput, signed, summarizeCashflows, toCashflow, type Cashflow } from "@/lib/cashflows";
import { withCashflows, summarize } from "@/lib/portfolioHistory";
import { computeExpectedMove, dailyMoveFromIv, formatExpectedMove, historicalVol, normIv } from "@/lib/expectedMove";
import { clampMove, projectWhatIf, WHAT_IF_PRESETS } from "@/lib/whatIf";
import { buildBlotter, cashflowEvents, decisionEvents, fleetAlertEvents, heartbeatEvents, parseBlotterQuery, priceAlertEvents, tradeEvents } from "@/lib/blotter";
import { preflight } from "@/lib/preflight";
import { PHASES, countdown, sessionPhase } from "@/lib/sessionPhase";
import { computeMilestones, GROWTH_MILESTONES } from "@/lib/milestones";
import { buildWeeklyScorecard, isWeekParam, strategyLines, weekLabel, weekStartOf } from "@/lib/weeklyScorecard";
import { nearestIndex } from "@/components/MultiChartSplitView";
import { recapLines } from "@/components/TradeRecapCard";
import { scorecardLines } from "@/components/WeeklyScorecard";

const KEY = "ingest-key";
const req = (method: string, url: string, body?: unknown, auth = `Bearer ${KEY}`) => new Request(`https://alena-mission-control.vercel.app${url}`, {
  method, headers: { authorization: auth, "content-type": "application/json" }, body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
});
beforeEach(() => { calls = []; rows = []; process.env.INGEST_API_KEY = KEY; delete process.env.INGEST_HMAC_SECRET; });
const cf = (o: Partial<Cashflow>): Cashflow => ({ id: 1, occurred_at: "2026-12-21T15:00:00.000Z", amount: 100, flow_type: "deposit", note: "", created_at: "2026-12-21T15:00:00.000Z", ...o });
// ET: 2026-12-28 is a Monday (EST, UTC-5)
const et = (hh: number, mm = 0) => new Date(Date.UTC(2026, 11, 28, hh + 5, mm));

describe("Round 9 DDL is 100% additive", () => {
  it("cashflow + weekly DDL only CREATE IF NOT EXISTS / ADD COLUMN IF NOT EXISTS", () => {
    const all = [...CASHFLOWS_DDL, ...WEEKLY_SCORECARD_DDL].join("\n");
    expect(all).not.toMatch(/\b(DROP|TRUNCATE|DELETE|RENAME|ALTER COLUMN)\b/i);
    for (const s of [...CASHFLOWS_DDL, ...WEEKLY_SCORECARD_DDL]) expect(s).toMatch(/IF NOT EXISTS/);
    expect(all).toContain("CREATE TABLE IF NOT EXISTS portfolio_cashflows");
    expect(all).toContain("ALTER TABLE portfolio_snapshots ADD COLUMN IF NOT EXISTS cash_flow DOUBLE PRECISION");
    expect(all).toContain("CHECK (flow_type IN ('deposit', 'withdrawal'))");
    expect(all).toContain("week_start DATE PRIMARY KEY");
  });
  it("schema.sql mirrors the migrations", () => {
    const s = readFileSync("db/schema.sql", "utf8");
    expect(s).toContain("CREATE TABLE IF NOT EXISTS portfolio_cashflows");
    expect(s).toContain("idx_portfolio_cashflows_occurred");
    expect(s).toContain("CREATE TABLE IF NOT EXISTS weekly_scorecards");
    expect(s).toContain("ADD COLUMN IF NOT EXISTS cash_flow");
  });
});

describe("cashflows lib", () => {
  it("summarizes deposits/withdrawals and signs", () => {
    const s = summarizeCashflows([cf({ amount: 250 }), cf({ amount: 50, flow_type: "withdrawal" })]);
    expect(s).toEqual({ net_cashflow_usd: 200, total_deposits_usd: 250, total_withdrawals_usd: 50, count: 2 });
    expect(signed(cf({ amount: 10, flow_type: "withdrawal" }))).toBe(-10);
    expect(toCashflow({ id: "3", amount: -20, flow_type: "withdrawal", occurred_at: "2026-01-01" }).amount).toBe(20);
  });
  it("validates input", () => {
    expect(parseCashflowInput({})).toMatch(/amount/);
    expect(parseCashflowInput({ amount: 0 })).toMatch(/amount/);
    expect(parseCashflowInput({ amount: 5, flow_type: "gift" })).toMatch(/flow_type/);
    expect(parseCashflowInput({ amount: 5, occurred_at: "nope" })).toMatch(/occurred_at/);
    expect((parseCashflowInput({ cash_flow: "-40" }) as any).flow_type).toBe("withdrawal");
    const v = parseCashflowInput({ cash_flow: -40 }) as any;
    expect(v.flow_type).toBe("withdrawal"); expect(v.amount).toBe(40);
    expect((parseCashflowInput({ amount: 100, flow_type: "deposit", note: "  top up " }) as any).note).toBe("top up");
  });
  it("separates trading P&L from deposits (Modified Dietz)", () => {
    const pts = [{ recorded_at: "2026-12-21T14:00:00Z", total_equity: 254 }, { recorded_at: "2026-12-22T14:00:00Z", total_equity: 600 }, { recorded_at: "2026-12-23T14:00:00Z", total_equity: 620 }];
    const p = cashflowPerformance(pts, [cf({ occurred_at: "2026-12-22T13:00:00Z", amount: 300 })]);
    expect(p.raw_change_usd).toBe(366); expect(p.net_cashflow_usd).toBe(300); expect(p.trading_pnl_usd).toBe(66);
    expect(p.trading_return_pct).toBeGreaterThan(10); expect(p.trading_return_pct).toBeLessThan(26);
    expect(p.raw_return_pct).toBeCloseTo(144.09, 1);
    expect(p.high_water_mark_usd).toBe(620); expect(p.drawdown_from_hwm_pct).toBe(0);
  });
  it("ignores flows outside the window and handles empty", () => {
    const pts = [{ recorded_at: "2026-12-21T14:00:00Z", total_equity: 300 }, { recorded_at: "2026-12-22T14:00:00Z", total_equity: 270 }];
    const p = cashflowPerformance(pts, [cf({ occurred_at: "2026-11-01T00:00:00Z", amount: 999 })]);
    expect(p.trading_pnl_usd).toBe(-30); expect(p.drawdown_from_hwm_pct).toBe(-10);
    expect(cashflowPerformance([], []).trading_pnl_usd).toBe(0);
  });
  it("annotates per-point cash_flow_usd and trading_return_pct", () => {
    const pts = [{ recorded_at: "2026-12-21T14:00:00Z", total_equity: 100 }, { recorded_at: "2026-12-22T14:00:00Z", total_equity: 210 }];
    const a = annotatePoints(pts, [cf({ occurred_at: "2026-12-22T10:00:00Z", amount: 100 })]);
    expect(a[0]).toMatchObject({ cash_flow_usd: 0, trading_return_pct: 0 });
    expect(a[1]).toMatchObject({ cash_flow_usd: 100, trading_return_pct: 10 });
  });
  it("withCashflows preserves every existing history field", () => {
    const base = summarize("all", [{ id: 1, recorded_at: "2026-12-21T14:00:00.000Z", total_equity: 254, cash: 0, buying_power: 0, day_pnl: 0, total_pnl: 0 }], "••12");
    const out = withCashflows(base, []);
    for (const k of Object.keys(base)) expect(out).toHaveProperty(k);
    expect(out.cashflow_summary).toHaveProperty("high_water_mark_usd");
    expect(out.points[0]).toHaveProperty("total_equity", 254);
    expect(out.cashflows).toEqual([]);
  });
});

describe("cashflows API", () => {
  it("guards auth on every verb", async () => {
    const { GET, POST, DELETE } = await import("@/app/api/portfolio/cashflows/route");
    expect((await GET(req("GET", "/api/portfolio/cashflows", undefined, ""))).status).toBe(401);
    expect((await POST(req("POST", "/api/portfolio/cashflows", { amount: 5 }, "Bearer no"))).status).toBe(401);
    expect((await DELETE(req("DELETE", "/api/portfolio/cashflows?id=1", undefined, ""))).status).toBe(401);
    expect(calls).toHaveLength(0);
  });
  it("GET returns cashflows + summary", async () => {
    rows = [{ id: 1, occurred_at: "2026-12-21T15:00:00Z", amount: 100, flow_type: "deposit", note: "", created_at: "2026-12-21T15:00:00Z" }];
    const { GET } = await import("@/app/api/portfolio/cashflows/route");
    const j = await (await GET(req("GET", "/api/portfolio/cashflows"))).json();
    expect(j.cashflows[0]).toMatchObject({ id: 1, amount: 100, flow_type: "deposit" });
    expect(j.summary).toEqual({ net_cashflow_usd: 100, total_deposits_usd: 100, total_withdrawals_usd: 0, count: 1 });
  });
  it("POST validates then inserts and returns 201", async () => {
    const { POST } = await import("@/app/api/portfolio/cashflows/route");
    expect((await POST(req("POST", "/api/portfolio/cashflows", { amount: "x" }))).status).toBe(400);
    expect((await POST(req("POST", "/api/portfolio/cashflows", "{bad"))).status).toBe(400);
    rows = [{ id: 9, occurred_at: "2026-12-27T15:00:00Z", amount: 250, flow_type: "deposit", note: "top up", created_at: "2026-12-27T15:00:00Z" }];
    const r = await POST(req("POST", "/api/portfolio/cashflows", { amount: 250, flow_type: "deposit", note: "top up" }));
    expect(r.status).toBe(201);
    const j = await r.json();
    expect(j.ok).toBe(true); expect(j.cashflow.id).toBe(9); expect(j.summary.total_deposits_usd).toBe(250);
    expect(calls.some((c) => c.text.includes("INSERT INTO portfolio_cashflows"))).toBe(true);
  });
  it("DELETE by query or body id", async () => {
    const { DELETE } = await import("@/app/api/portfolio/cashflows/route");
    expect((await DELETE(req("DELETE", "/api/portfolio/cashflows"))).status).toBe(400);
    expect((await DELETE(req("DELETE", "/api/portfolio/cashflows?id=abc"))).status).toBe(400);
    const a = await (await DELETE(req("DELETE", "/api/portfolio/cashflows?id=4"))).json();
    expect(a).toMatchObject({ ok: true, deleted_id: 4 }); expect(a.summary.count).toBe(0);
    const b = await (await DELETE(req("DELETE", "/api/portfolio/cashflows", { id: 7 }))).json();
    expect(b.deleted_id).toBe(7);
    expect(calls.filter((c) => c.text.includes("DELETE FROM portfolio_cashflows WHERE id")).map((c) => c.values[0])).toEqual([4, 7]);
  });
  it("history route returns additive cashflow fields", async () => {
    rows = [{ id: 1, recorded_at: "2026-12-21T15:00:00Z", account_mask: "x", total_equity: 254, cash: 0, buying_power: 0, day_pnl: 0, total_pnl: 0 }];
    const { GET } = await import("@/app/api/portfolio/history/route");
    const j = await (await GET(req("GET", "/api/portfolio/history?range=all"))).json();
    expect(j).toHaveProperty("points"); expect(j).toHaveProperty("milestones"); expect(j).toHaveProperty("total_return_usd");
    expect(j).toHaveProperty("cashflow_summary.trading_pnl_usd"); expect(j).toHaveProperty("cashflows");
  });
});

describe("expected move", () => {
  it("uses ATM IV first and normalizes percent IV", () => {
    expect(normIv(18)).toBe(0.18); expect(normIv(0.18)).toBe(0.18); expect(normIv(null)).toBeNull();
    const m = computeExpectedMove({ symbol: "SPY", price: 600, atmIv: 15.874, vix: 30 })!;
    expect(m.source).toBe("ATM IV"); expect(m.move).toBeCloseTo(dailyMoveFromIv(600, 0.15874), 2); expect(m.move).toBeCloseTo(6, 1);
    expect(m.upper).toBeCloseTo(606, 0); expect(formatExpectedMove(m)).toMatch(/^±\$\d+\.\d{2} \(±\d+\.\d{2}%\)$/);
  });
  it("falls back to straddle, VIX, then HV; never fabricates", () => {
    expect(computeExpectedMove({ symbol: "SPY", price: 600, straddle: 7 })!.source).toBe("ATM Straddle");
    const v = computeExpectedMove({ symbol: "SPY", price: 600, vix: 16 })!; expect(v.source).toBe("VIX 1σ"); expect(v.pct).toBeCloseTo(1.01, 2);
    expect(computeExpectedMove({ symbol: "QQQ", price: 500, vix: 16 })!.iv).toBeCloseTo(0.192, 3);
    const closes = Array.from({ length: 30 }, (_, i) => 100 * (1 + 0.01 * Math.sin(i)));
    expect(historicalVol(closes)).toBeGreaterThan(0);
    expect(computeExpectedMove({ symbol: "NVDA", price: 100, closes })!.source).toBe("Est. HV");
    expect(computeExpectedMove({ symbol: "SPY", price: 600 })).toBeNull();
    expect(computeExpectedMove({ symbol: "SPY", price: null, atmIv: 0.2 })).toBeNull();
    expect(historicalVol([1, 2, 3])).toBeNull();
  });
});

describe("what-if", () => {
  it("has exact presets and clamps", () => {
    expect([...WHAT_IF_PRESETS]).toEqual([-2, -1, -0.5, 0, 0.5, 1, 2]);
    expect(clampMove(9)).toBe(5); expect(clampMove(-9)).toBe(-5); expect(clampMove(NaN)).toBe(0);
  });
  it("delta/gamma approximation", () => {
    const r = projectWhatIf({ spot: 100, delta: 50, gamma: 2, multiplier: 1, qty: 1, marketValue: 200, equity: 1000 }, 1);
    expect(r.method).toBe("delta-gamma"); expect(r.pnl).toBe(51); expect(r.pctOfPosition).toBe(25.5); expect(r.pctOfEquity).toBe(5.1); expect(r.newSpot).toBe(101);
    expect(projectWhatIf({ spot: 100, delta: 50, multiplier: 1 }, 0).pnl).toBe(0);
  });
  it("intrinsic payoff fallback for spreads", () => {
    const r = projectWhatIf({ spot: 100, cost: 150, legs: [{ type: "call", strike: 100, qty: 1 }, { type: "call", strike: 102, qty: 1, side: "short" }] }, 2);
    expect(r.method).toBe("intrinsic"); expect(r.pnl).toBe(50);
    expect(projectWhatIf({ spot: 100, cost: 150, legs: [{ type: "put", strike: 100, qty: 1 }] }, -1).pnl).toBe(-50);
  });
  it("linear and none", () => {
    expect(projectWhatIf({ spot: 50, marketValue: 1000 }, -2)).toMatchObject({ method: "linear", pnl: -20 });
    expect(projectWhatIf({ spot: null, delta: 1 }, 1).method).toBe("none");
    expect(projectWhatIf({ spot: 10 }, 1).pnl).toBeNull();
  });
});

describe("blotter", () => {
  it("parses query", () => {
    expect(parseBlotterQuery(new URL("https://x/api/blotter"))).toEqual({ category: "all", limit: 60 });
    expect(parseBlotterQuery(new URL("https://x/api/blotter?category=Trades&limit=999"))).toEqual({ category: "trades", limit: 200 });
    expect(parseBlotterQuery(new URL("https://x/api/blotter?category=bogus"))).toMatch(/category/);
  });
  it("normalizes all sources and sorts newest first", () => {
    const now = new Date("2026-12-28T15:00:00Z");
    const ev = [
      tradeEvents([{ id: "t1", symbol: "spy", side: "long", qty: 1, entry_price: 1, opened_at: "2026-12-28T14:00:00Z", closed_at: "2026-12-28T14:30:00Z", pnl: -12, outcome: "loss" }]),
      decisionEvents([{ id: "d1", timestamp: "2026-12-28T13:59:00Z", symbol: "SPY", action: "enter", strategy: "ORB", rationale: "break" }]),
      priceAlertEvents([{ id: "a1", symbol: "QQQ", direction: "above", target_price: 500, triggered_at: "2026-12-28T14:10:00Z" }, { id: "a2", symbol: "QQQ" }]),
      fleetAlertEvents([{ alert_key: "claude", last_status: "exhausted", last_alerted_at: "2026-12-28T12:00:00Z" }]),
      cashflowEvents([{ id: 5, amount: 100, flow_type: "deposit", occurred_at: "2026-12-27T12:00:00Z" }]),
      heartbeatEvents([{ machine_id: "studio", last_seen: "2026-12-28T14:00:00Z", is_leader: true }], now),
    ];
    const b = buildBlotter(ev, "all", 60, now);
    expect(b.counts).toEqual({ all: 7, trades: 2, signals: 1, alerts: 2, system: 2 });
    expect(b.events[0].id).toBe("trade:t1:close"); expect(b.events[0].severity).toBe("warn"); expect(b.events[0].pnl_usd).toBe(-12); expect(b.events[0].symbol).toBe("SPY");
    for (let i = 1; i < b.events.length; i++) expect(Date.parse(b.events[i - 1].timestamp)).toBeGreaterThanOrEqual(Date.parse(b.events[i].timestamp));
    expect(b.events.find((e) => e.source === "ai_fleet_alert_state")!.severity).toBe("critical");
    expect(b.events.find((e) => e.source === "machine_heartbeats")!.severity).toBe("warn");
    for (const e of b.events) { expect(["trades", "signals", "alerts", "system"]).toContain(e.category); expect(["info", "success", "warn", "critical"]).toContain(e.severity); }
    const t = buildBlotter(ev, "alerts", 1, now); expect(t.events).toHaveLength(1); expect(t.counts.all).toBe(7); expect(t.category).toBe("alerts");
  });
  it("route guards and validates", async () => {
    const { GET } = await import("@/app/api/blotter/route");
    expect((await GET(req("GET", "/api/blotter", undefined, ""))).status).toBe(401);
    expect((await GET(req("GET", "/api/blotter?category=nope"))).status).toBe(400);
    const j = await (await GET(req("GET", "/api/blotter?category=trades&limit=5"))).json();
    expect(j).toMatchObject({ category: "trades", counts: { all: 0 }, events: [] }); expect(j.generated_at).toBeTruthy();
  });
});

describe("preflight", () => {
  const acct = { total_equity: 1000, buying_power: 800, day_realized_pnl: 0, day_unrealized_pnl: 0, max_risk_per_trade_pct: 25, daily_loss_cap_pct: 24, daily_trades_count: 0, daily_trades_limit: 2 };
  it("passes all 5 for a clean trade mid-session", () => {
    const r = preflight({ max_loss: 100, bid: 1.0, ask: 1.04 }, acct, et(10, 30));
    expect(r.checks.map((c) => c.id)).toEqual(["risk", "daily_loss", "session", "liquidity", "pdt"]);
    expect(r.status).toBe("pass"); expect(r.passed).toBe(5);
  });
  it("fails each guardrail with reasons", () => {
    const r = preflight({ max_loss: 900, bid: 1, ask: 1.5, dte: 0 }, { ...acct, day_realized_pnl: -350, daily_trades_count: 2 }, et(15, 25));
    const by = Object.fromEntries(r.checks.map((c) => [c.id, c.status]));
    expect(by).toEqual({ risk: "fail", daily_loss: "fail", session: "fail", liquidity: "fail", pdt: "fail" });
    expect(r.status).toBe("fail"); for (const c of r.checks) expect(c.reason.length).toBeGreaterThan(3);
  });
  it("warns on missing data and near closeout", () => {
    const r = preflight({ dte: 0 }, null, et(15, 10));
    expect(r.status).toBe("warn"); expect(r.checks.find((c) => c.id === "session")!.reason).toMatch(/10m/);
    expect(preflight({}, acct, new Date("2026-12-27T15:00:00Z")).checks.find((c) => c.id === "session")!.status).toBe("warn");
  });
});

describe("session phase", () => {
  it("walks the six phases", () => {
    expect(PHASES.map((p) => p.label)).toEqual(["Pre-Market", "Open Drive", "Prime", "Midday", "3:20 PM Closeout", "After-Hours"]);
    expect(sessionPhase(et(8)).id).toBe("pre"); expect(sessionPhase(et(9, 45)).id).toBe("open_drive");
    expect(sessionPhase(et(10, 45)).id).toBe("prime"); expect(sessionPhase(et(13)).id).toBe("midday");
    expect(sessionPhase(et(15, 30)).id).toBe("closeout"); expect(sessionPhase(et(17)).id).toBe("after");
    expect(sessionPhase(et(2)).id).toBe("closed"); expect(sessionPhase(new Date("2026-12-27T15:00:00Z")).label).toBe("Market Closed");
  });
  it("progress + countdown", () => {
    const s = sessionPhase(et(9, 45)); expect(s.progressPct).toBe(50); expect(s.secondsToNext).toBe(900); expect(s.nextLabel).toBe("Prime");
    expect(sessionPhase(et(15, 0)).secondsToNext).toBe(1200);
    expect(countdown(3725)).toBe("1h 02m 05s"); expect(countdown(null)).toBe("—");
  });
});

describe("milestones", () => {
  it("ladder, HWM, drawdown, distance", () => {
    expect([...GROWTH_MILESTONES]).toEqual([254, 500, 1000, 2500, 5000]);
    const m = computeMilestones(750, [254, 900, 700]);
    expect(m.reached).toEqual([254, 500]); expect(m.next).toBe(1000); expect(m.toNextUsd).toBe(250); expect(m.toNextPct).toBeCloseTo(33.33, 2);
    expect(m.hwm).toBe(900); expect(m.drawdownPct).toBeCloseTo(-16.67, 2); expect(m.progressPct).toBe(50);
    expect(m.rungs.find((r) => r.current)!.value).toBe(1000);
    expect(computeMilestones(6000).next).toBeNull(); expect(computeMilestones(6000).progressPct).toBe(100);
    expect(computeMilestones(null).equity).toBeNull();
  });
});

describe("weekly scorecard", () => {
  it("week helpers", () => {
    expect(weekStartOf("2026-12-27")).toBe("2026-12-21"); expect(weekStartOf("2026-12-28")).toBe("2026-12-28"); expect(weekStartOf("2026-12-23")).toBe("2026-12-21");
    expect(isWeekParam("2026-12-21")).toBe(true); expect(isWeekParam("12/21")).toBe(false); expect(isWeekParam(null)).toBe(false);
    expect(weekLabel("2026-12-21")).toBe("Week of Dec 21 – Dec 27");
  });
  it("builds a full contract payload", () => {
    const s = buildWeeklyScorecard({
      week_start: "2026-12-21",
      history: [{ recorded_at: "2026-12-21T14:00:00Z", total_equity: 254 }, { recorded_at: "2026-12-26T21:00:00Z", total_equity: 600 }],
      cashflows: [{ id: 1, occurred_at: "2026-12-22T12:00:00Z", amount: 300, flow_type: "deposit" }],
      trades: [{ strategy: "ORB", pnl: 40, outcome: "win" }, { strategy: "ORB", pnl: 20, outcome: "win" }, { strategy: "VWAP", pnl: -14, outcome: "loss" }, { strategy: "X", pnl: null }],
      shadow: [{ pnl: 30 }, { pnl: 5 }], usage: [{ provider: "openai", spend_usd: 1.5 }, { provider: "openai", spend_usd: 0.5 }, { provider: "anthropic", spend_usd: 3 }],
      available_weeks: ["2026-12-14"], now: new Date("2026-12-28T02:00:00Z"),
    });
    expect(s).toMatchObject({ week_start: "2026-12-21", week_end: "2026-12-27", trading_pnl_usd: 46, net_cashflow_usd: 300, start_equity_usd: 254, end_equity_usd: 600,
      trade_count: 3, win_count: 2, loss_count: 1, win_rate_pct: 66.67, live_vs_shadow: { live_pnl_usd: 46, shadow_pnl_usd: 35, delta_usd: 11 } });
    expect(s.best_strategy).toMatchObject({ name: "ORB", pnl_usd: 60, trades: 2, win_rate_pct: 100 });
    expect(s.worst_strategy).toMatchObject({ name: "VWAP", pnl_usd: -14 });
    expect(s.ai_spend).toEqual({ total_usd: 5, by_provider: [{ provider: "anthropic", spend_usd: 3 }, { provider: "openai", spend_usd: 2 }] });
    expect(s.available_weeks).toEqual(["2026-12-21", "2026-12-14"]); expect(s.summary_note).toMatch(/3 trades/);
    expect(scorecardLines(s as any).length).toBe(7);
  });
  it("empty week is honest", () => {
    const s = buildWeeklyScorecard({ week_start: "2026-12-28", history: [], cashflows: [], trades: [], shadow: [], usage: [] });
    expect(s).toMatchObject({ trade_count: 0, best_strategy: null, worst_strategy: null, start_equity_usd: null, summary_note: "No closed trades this week." });
    expect(strategyLines([])).toEqual([]);
  });
  it("routes: GET validates/guards, POST persists additively", async () => {
    const { GET, POST } = await import("@/app/api/scorecard/weekly/route");
    expect((await GET(req("GET", "/api/scorecard/weekly", undefined, ""))).status).toBe(401);
    expect((await GET(req("GET", "/api/scorecard/weekly?week=bad"))).status).toBe(400);
    const j = await (await GET(req("GET", "/api/scorecard/weekly?week=2026-12-24"))).json();
    expect(j.week_start).toBe("2026-12-21"); expect(j).toHaveProperty("ai_spend.by_provider");
    expect((await POST(req("POST", "/api/scorecard/weekly", { week: "x" }))).status).toBe(400);
    expect((await POST(req("POST", "/api/scorecard/weekly", {}, ""))).status).toBe(401);
    const p = await (await POST(req("POST", "/api/scorecard/weekly", { week: "2026-12-21", summary_note: "Solid week" }))).json();
    expect(p).toMatchObject({ ok: true, week_start: "2026-12-21", summary_note: "Solid week" });
    expect(calls.some((c) => c.text.includes("INSERT INTO weekly_scorecards") && c.text.includes("ON CONFLICT (week_start)"))).toBe(true);
  });
});

describe("UI helpers", () => {
  it("synced crosshair nearest index", () => {
    const bars = [{ ts: "2026-12-28T14:30:00Z" }, { ts: "2026-12-28T14:35:00Z" }, { ts: "2026-12-28T14:40:00Z" }];
    expect(nearestIndex(bars, Date.parse("2026-12-28T14:36:00Z"))).toBe(1); expect(nearestIndex(bars, null)).toBeNull(); expect(nearestIndex([], 1)).toBeNull();
  });
  it("recap card masks dollars but keeps % and R", () => {
    const t = { symbol: "SPY", strategy: "ORB", pnl: 25, entry_price: 1, qty: 1, instrument_type: "option", risk_usd: 50, closed_at: "2026-12-26T19:00:00Z", outcome: "win" };
    const masked = recapLines(t, true);
    expect(masked.find((l) => l.label === "P&L")!.value).toBe("$•••");
    expect(masked.find((l) => l.label === "Return")!.value).toMatch(/25/);
    expect(masked.find((l) => l.label === "R-multiple")!.value).toBe("+0.50R");
    expect(masked.find((l) => l.label === "Result")!.value).toBe("WIN");
    expect(recapLines(t, false).find((l) => l.label === "P&L")!.value).toMatch(/\$25/);
  });
  it("no forbidden features or private network references", () => {
    for (const f of ["components/DashboardShell.tsx", "app/page.tsx", "components/EquityCurve.tsx", "components/TradeRecapCard.tsx", "components/WeeklyScorecard.tsx"])
      expect(readFileSync(f, "utf8")).not.toMatch(/tailscale|privacy blur|face id/i);
  });
});
