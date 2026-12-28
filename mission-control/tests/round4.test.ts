import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
let respond: (text: string, values: unknown[]) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    return Promise.resolve(respond(text, values));
  },
}));
const apns = vi.fn(async () => ({ configured: true, sent: 1, failed: 0, devices: 1, pruned: 0 }));
vi.mock("@/lib/apns", () => ({ sendApnsAlert: (...a: unknown[]) => (apns as any)(...a) }));

import { verifySignature } from "@/lib/auth";
import { dispatchReroll, toControl } from "@/lib/control";
import { computeHouseMoneyScaleOut, parseHouseMoneyFields } from "@/lib/houseMoney";
import { HOUSE_MONEY_DDL, MARKET_INTERNALS_DDL, PRICE_ALERTS_DDL, ensurePriceAlertsSchema } from "@/lib/migrate";
import { normalizeOpenPosition, normalizePositionRow } from "@/lib/options";
import { buildPortfolioCalendar, monthBounds } from "@/lib/portfolioCalendar";
import { _resetEarningsCache, loadCalendar, macroEvents, MACRO_EVENTS } from "@/lib/calendar";
import { computeRegime, orderItems, parseIngestItems, parseYahooChart } from "@/lib/marketInternals";
import { isCrossed, parseCreate } from "@/lib/priceAlerts";
import * as positions from "@/app/api/positions/route";
import * as portfolioCal from "@/app/api/portfolio/calendar/route";
import * as calendar from "@/app/api/calendar/route";
import * as internals from "@/app/api/market/internals/route";
import * as alerts from "@/app/api/price-alerts/route";

const KEY = "ingest-key";
const req = (url: string, method = "GET", body?: unknown, headers: Record<string, string> = { authorization: `Bearer ${KEY}` }) =>
  new Request(`https://alena.example.com${url}`, { method, headers: { "content-type": "application/json", ...headers },
    body: body === undefined ? undefined : JSON.stringify(body) });
const find = (re: RegExp) => calls.filter((c) => re.test(c.text));
const ENV = ["BROKERAGE_REROLL_WEBHOOK_URL", "BROKERAGE_REROLL_WEBHOOK_SECRET", "GROK_WEBHOOK_SECRET", "FINNHUB_API_KEY", "INGEST_HMAC_SECRET"];

beforeEach(() => {
  calls.length = 0; respond = () => []; apns.mockClear(); _resetEarningsCache();
  process.env.INGEST_API_KEY = KEY; process.env.SESSION_SECRET = "sess";
  for (const k of ENV) delete process.env[k];
});
afterEach(() => vi.unstubAllGlobals());

describe("reroll webhook HMAC", () => {
  const control = toControl(null, "2026-12-28");
  it("returns false when URL unset", async () => { expect(await dispatchReroll(control)).toBe(false); });
  it("signs body with x-signature and stripe-signature when secret set", async () => {
    process.env.BROKERAGE_REROLL_WEBHOOK_URL = "https://hook.example/reroll";
    process.env.BROKERAGE_REROLL_WEBHOOK_SECRET = "whsec";
    const f = vi.fn(async () => new Response("ok"));
    vi.stubGlobal("fetch", f);
    expect(await dispatchReroll(control)).toBe(true);
    const init = (f.mock.calls[0] as any)[1];
    expect(init.headers["x-signature"]).toMatch(/^t=\d+,v1=[0-9a-f]{64}$/);
    expect(init.headers["stripe-signature"]).toBe(init.headers["x-signature"]);
    expect(verifySignature("whsec", init.headers["x-signature"], init.body)).toBe(true);
  });
  it("falls back to GROK_WEBHOOK_SECRET and omits signature with no secret", async () => {
    process.env.BROKERAGE_REROLL_WEBHOOK_URL = "https://hook.example/reroll";
    const f = vi.fn(async () => new Response("ok"));
    vi.stubGlobal("fetch", f);
    await dispatchReroll(control);
    expect((f.mock.calls[0] as any)[1].headers["x-signature"]).toBeUndefined();
    process.env.GROK_WEBHOOK_SECRET = "grok";
    await dispatchReroll(control);
    const init = (f.mock.calls[1] as any)[1];
    expect(verifySignature("grok", init.headers["x-signature"], init.body)).toBe(true);
  });
});

describe("house money", () => {
  it("computes trim plan per contract formula", () => {
    const h = computeHouseMoneyScaleOut({ qty: 4, avg_entry: -2.5, is_option: true });
    expect(h).toMatchObject({ eligible: true, multiplier: 100, trim_qty: 2, total_cost_basis: 1000, trim_target_price: 5, remaining_runners: 2, risk_free_runner: false });
    const odd = computeHouseMoneyScaleOut({ qty: 3, avg_entry: 10, initial_cost_recovered: true });
    expect(odd).toMatchObject({ multiplier: 1, trim_qty: 2, trim_target_price: 15, remaining_runners: 1, risk_free_runner: true });
    expect(computeHouseMoneyScaleOut({ qty: 2, avg_entry: 1, trim_qty: 5 }).trim_qty).toBe(1);
    expect(computeHouseMoneyScaleOut({ qty: 1, avg_entry: 1 }).eligible).toBe(false);
  });
  it("parses optional fields and rejects bad types", () => {
    expect(parseHouseMoneyFields({})).toEqual({});
    expect(parseHouseMoneyFields({ scaled_out: true, contracts_trimmed: 2 })).toEqual({ scaled_out: true, contracts_trimmed: 2 });
    expect(parseHouseMoneyFields({ scaled_out: "yes" })).toMatch(/boolean/);
    expect(parseHouseMoneyFields({ contracts_trimmed: -1 })).toMatch(/integer/);
  });
  it("DDL is non-destructive", () => {
    for (const s of HOUSE_MONEY_DDL) expect(s).toMatch(/^ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS/);
    expect(HOUSE_MONEY_DDL.join(" ")).toMatch(/scaled_out BOOLEAN DEFAULT FALSE[\s\S]*initial_cost_recovered BOOLEAN DEFAULT FALSE[\s\S]*contracts_trimmed INTEGER/);
  });
  it("normalizes legacy rows and open_positions with defaults", () => {
    const row = normalizePositionRow({ symbol: "SPY", qty: "4", avg_entry: "500" });
    expect(row).toMatchObject({ scaled_out: false, initial_cost_recovered: false, contracts_trimmed: null });
    const op = normalizeOpenPosition({ symbol: "nvda", qty: 6, avg_entry: 2, scaled_out: true, contracts_trimmed: 3 }, 0) as any;
    expect(op).toMatchObject({ symbol: "NVDA", scaled_out: true, contracts_trimmed: 3 });
    expect(op.house_money).toMatchObject({ risk_free_runner: false, status: "partial_trim" }); // trim alone does not prove recovery
    expect(normalizeOpenPosition({ symbol: "X", scaled_out: 3 }, 1)).toMatch(/open_positions\[1\]/);
  });
  it("positions POST preserves stored values when fields omitted", async () => {
    const r = await positions.POST(req("/api/positions", "POST", { symbol: "SPY", side: "long", qty: 2, avg_entry: 500 }));
    expect(r.status).toBe(200);
    const ins = find(/INSERT INTO position_monitors/)[0];
    expect(ins.text).toMatch(/scaled_out = COALESCE\(\?::boolean, position_monitors.scaled_out\)/);
    expect(ins.values).toContain(null);
    await positions.POST(req("/api/positions", "POST", { symbol: "SPY", side: "long", qty: 2, avg_entry: 500, scaled_out: true, contracts_trimmed: 1 }));
    const v = find(/INSERT INTO position_monitors/)[1].values;
    expect(v).toContain(true); expect(v).toContain(1);
    expect((await positions.POST(req("/api/positions", "POST", { symbol: "SPY", side: "long", qty: 2, avg_entry: 1, scaled_out: "x" }))).status).toBe(400);
  });
  it("positions GET surfaces fields", async () => {
    respond = (t) => (/FROM position_monitors/.test(t) ? [{ symbol: "SPY", qty: "2", avg_entry: "1", scaled_out: true }] : []);
    const j = await (await positions.GET(req("/api/positions"))).json();
    expect(j.positions[0]).toMatchObject({ scaled_out: true, initial_cost_recovered: false, contracts_trimmed: null });
  });
});

describe("portfolio calendar", () => {
  const trades = [
    { id: "a", symbol: "SPY", pnl: "100", closed_at: "2026-12-03T15:00:00Z", opened_at: "2026-12-03T14:40:00Z" },
    { id: "b", symbol: "QQQ", pnl: "-40", closed_at: "2026-12-03T18:00:00Z" },
    { id: "c", symbol: "NVDA", pnl: "-25", closed_at: "2026-12-04T02:00:00Z" }, // 21:00 ET Dec 3
    { id: "d", symbol: "AAPL", pnl: "50", closed_at: "2026-12-01T04:00:00Z" }, // Nov 30 ET — excluded
    { id: "e", symbol: "TSLA", pnl: null, closed_at: null, opened_at: "2026-12-10T15:00:00Z", outcome: "open" },
  ];
  it("aggregates real trades by ET date with summary", () => {
    const c = buildPortfolioCalendar("2026-12", trades, [{ id: "x", timestamp: "2026-12-03T14:30:00Z", symbol: "SPY" }],
      [{ brief_date: "2026-12-03", type: "post_close", title: "Wrap" }], 1000);
    expect(c.month).toBe("2026-12");
    const d3 = c.days.find((d) => d.date === "2026-12-03")!;
    expect(d3).toMatchObject({ realized_pnl: 35, realized_pnl_pct: 3.5, trade_count: 3, wins: 1, losses: 2, decisions_count: 1, has_post_close_brief: true });
    expect(c.days.some((d) => d.date === "2026-11-30")).toBe(false);
    expect(c.days.find((d) => d.date === "2026-12-10")).toMatchObject({ trade_count: 1, realized_pnl: 0 });
    expect(c.summary).toMatchObject({ net_pnl: 35, trading_days: 2, green_days: 1, red_days: 0, flat_days: 1, total_trades: 4, wins: 1, losses: 2, win_rate: 33.33 });
  });
  it("empty month and zero equity fallback", () => {
    expect(buildPortfolioCalendar("2027-01", [], [], [], 0)).toMatchObject({ days: [], summary: { net_pnl: 0, total_trades: 0, win_rate: null } });
    expect(buildPortfolioCalendar("2026-12", [trades[0]], [], [], 0).days[0].realized_pnl_pct).toBeNull(); // unknown equity: no fabricated %
    expect(monthBounds("2026-12").to).toBe("2027-01-02T00:00:00.000Z");
  });
  it("route: auth, validation, and real queries", async () => {
    expect((await portfolioCal.GET(req("/api/portfolio/calendar", "GET", undefined, {}))).status).toBe(401);
    expect((await portfolioCal.GET(req("/api/portfolio/calendar?month=2026-13"))).status).toBe(400);
    respond = (t) => (/FROM portfolio_trades/.test(t) ? trades : /FROM portfolio_snapshots/.test(t) ? [{ total_equity: "1000" }] : []);
    const j = await (await portfolioCal.GET(req("/api/portfolio/calendar?month=2026-12"))).json();
    expect(j.summary.net_pnl).toBe(35);
    expect(find(/FROM daily_briefs WHERE type = 'post_close'/).length).toBe(1);
    const d = await (await portfolioCal.GET(req("/api/portfolio/calendar"))).json();
    expect(d.month).toMatch(/^\d{4}-\d{2}$/);
  });
});

describe("catalyst calendar", () => {
  it("has required macro dates", () => {
    const fomc = MACRO_EVENTS.filter((e) => e.kind === "FOMC").map((e) => e.date);
    expect(fomc).toEqual(["2027-01-27", "2027-03-17", "2027-04-28", "2027-06-16"]);
    expect(MACRO_EVENTS.filter((e) => e.kind === "CPI")).toHaveLength(6);
    expect(MACRO_EVENTS.filter((e) => e.kind === "GDP").map((e) => e.date)).toEqual(["2027-01-28", "2027-04-29"]);
  });
  it("computes days_until and vol flags", () => {
    const ev = macroEvents("2026-12-27", 30);
    const nfp = ev.find((e) => e.id === "macro:nfp:2027-01-08")!;
    expect(nfp).toMatchObject({ days_until: 12, high_volatility_expected: true, category: "macro", impact: "high", symbol: null });
    expect(ev.find((e) => e.id.startsWith("macro:ppi"))!.high_volatility_expected).toBe(false);
    expect(ev.every((e) => e.days_until <= 30)).toBe(true);
  });
  it("merges Yahoo earnings, survives rate limits, and caches", async () => {
    const f = vi.fn(async (url: string) => url.includes("/NVDA")
      ? new Response(JSON.stringify({ quoteSummary: { result: [{ calendarEvents: { earnings: { earningsDate: [{ raw: Date.parse("2027-01-20T21:00:00Z") / 1000 }] } } }] } }))
      : new Response("rate", { status: 429 }));
    vi.stubGlobal("fetch", f);
    respond = (t) => (/watchlist_symbols/.test(t) ? [{ symbol: "SPY" }, { symbol: "AMD" }] : []);
    const now = new Date("2026-12-27T15:00:00Z");
    const j = await loadCalendar({ days: 30, type: "earnings", now });
    expect(j.events).toEqual([expect.objectContaining({ id: "earnings:NVDA:2027-01-20", days_until: 24, high_volatility_expected: true, category: "earnings" })]);
    expect(f.mock.calls.some((c) => String(c[0]).includes("/AMD"))).toBe(true);
    const n = f.mock.calls.length;
    await loadCalendar({ days: 30, type: "all", now });
    expect(f.mock.calls.length).toBe(n);
  });
  it("route clamps days and requires auth", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => { throw new Error("offline"); }));
    expect((await calendar.GET(req("/api/calendar", "GET", undefined, {}))).status).toBe(401);
    const j = await (await calendar.GET(req("/api/calendar?days=999&type=macro"))).json();
    expect(j.days_ahead).toBe(180);
    expect((await (await calendar.GET(req("/api/calendar?days=0"))).json()).days_ahead).toBe(1);
    expect((await (await calendar.GET(req("/api/calendar"))).json()).days_ahead).toBe(30);
  });
});

describe("market internals", () => {
  const it7 = (vix: number, pcts: number[]) => orderItems([{ symbol: "^VIX", price: vix }, ...["XLK", "SMH", "XLF", "XLE"].map((s, i) => ({ symbol: s, price: 1, change_pct: pcts[i] }))]);
  it("regime rules", () => {
    expect(computeRegime(it7(15, [1, 1, 1, -1]))).toBe("Risk-On");
    expect(computeRegime(it7(23, [1, 1, 1, 1]))).toBe("Risk-Off");
    expect(computeRegime(it7(19, [-1, -1, -1, 1]))).toBe("Risk-Off");
    expect(computeRegime(it7(19, [1, 1, 1, 1]))).toBe("Mixed");
    expect(orderItems([]).map((i) => i.symbol)).toEqual(["^VIX", "^TNX", "DX-Y.NYB", "XLK", "SMH", "XLF", "XLE"]);
    expect(MARKET_INTERNALS_DDL[0]).toMatch(/CREATE TABLE IF NOT EXISTS market_internals/);
  });
  it("parses yahoo + ingest", () => {
    expect(parseYahooChart({ chart: { result: [{ meta: { regularMarketPrice: 110, chartPreviousClose: 100 } }] } }, "XLK")).toMatchObject({ price: 110, change: 10, change_pct: 10, group: "sector" });
    expect(parseIngestItems([{ symbol: "FOO", price: 1 }])).toMatch(/must be one of/);
    expect(parseIngestItems([])).toMatch(/non-empty/);
  });
  it("GET uses fresh cache without network", async () => {
    const now = new Date().toISOString();
    respond = (t) => (/FROM market_internals/.test(t) ? orderItems([]).map((i) => ({ ...i, price: 10, change_pct: 1, updated_at: now })) : []);
    const f = vi.fn(); vi.stubGlobal("fetch", f);
    const j = await (await internals.GET(req("/api/market/internals"))).json();
    expect(j).toMatchObject({ source: "cache", regime: "Risk-On" });
    expect(f).not.toHaveBeenCalled();
  });
  it("GET refreshes when empty and upserts", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ chart: { result: [{ meta: { regularMarketPrice: 25, chartPreviousClose: 26 } }] } }))));
    const j = await (await internals.GET(req("/api/market/internals"))).json();
    expect(j.source).toBe("live"); expect(j.items).toHaveLength(7); expect(j.regime).toBe("Risk-Off");
    expect(find(/INSERT INTO market_internals/)).toHaveLength(7);
  });
  it("POST ingest requires machine auth", async () => {
    const body = { items: [{ symbol: "^vix", price: 17, change: -1, change_pct: -5.5 }] };
    expect((await internals.POST(req("/api/market/internals", "POST", body, {}))).status).toBe(401);
    const j = await (await internals.POST(req("/api/market/internals", "POST", body))).json();
    expect(j).toMatchObject({ ok: true, upserted: 1, source: "watcher" });
    expect(find(/INSERT INTO market_internals/)[0].values[0]).toBe("^VIX");
  });
});

describe("price alerts", () => {
  const row = { id: "a1", symbol: "SPY", target_price: 600, direction: "above", label: "ATH", note: null, active: true, triggered_at: null, triggered_price: null, created_at: "2026-12-27T00:00:00Z" };
  it("validation + crossing", () => {
    expect(parseCreate({ symbol: "spy", target_price: 600, direction: "above" })).toMatchObject({ symbol: "SPY" });
    expect(parseCreate({ symbol: "SPY", target_price: -1, direction: "above" })).toMatch(/positive/);
    expect(parseCreate({ symbol: "SPY", target_price: 1, direction: "up" })).toMatch(/direction/);
    expect(isCrossed({ direction: "above", target_price: 600 }, 600)).toBe(true);
    expect(isCrossed({ direction: "below", target_price: 600 }, 601)).toBe(false);
    expect(PRICE_ALERTS_DDL[0]).toMatch(/CHECK \(direction IN \('above','below'\)\)/);
  });
  it("GET filters", async () => {
    respond = (t) => (/FROM price_alerts/.test(t) ? [row] : []);
    expect((await alerts.GET(req("/api/price-alerts", "GET", undefined, {}))).status).toBe(401);
    const j = await (await alerts.GET(req("/api/price-alerts?symbol=spy&active=true"))).json();
    expect(j.alerts[0]).toMatchObject({ id: "a1", target_price: 600, active: true });
    expect(find(/FROM price_alerts/)[0].values).toEqual(["SPY", "SPY", true, true]);
  });
  it("POST create, trigger (push once), PATCH toggle, DELETE", async () => {
    respond = (t) => (/INSERT INTO price_alerts|UPDATE price_alerts|SELECT \* FROM price_alerts/.test(t) ? [row] : /DELETE/.test(t) ? [{ id: "a1" }] : []);
    expect((await alerts.POST(req("/api/price-alerts", "POST", { symbol: "SPY", target_price: 600, direction: "above" }, {}))).status).toBe(401);
    const c = await (await alerts.POST(req("/api/price-alerts", "POST", { symbol: "SPY", target_price: 600, direction: "above" }))).json();
    expect(c).toMatchObject({ ok: true, alert: { id: "a1" } });
    respond = (t) => (/UPDATE price_alerts/.test(t) ? [{ ...row, active: false, triggered_price: 601, triggered_at: "2026-12-28T15:00:00Z" }] : []);
    const t = await (await alerts.POST(req("/api/price-alerts", "POST", { id: "a1", mark_triggered: true, triggered_price: 601 }))).json();
    expect(t).toMatchObject({ ok: true, apns_sent: true, alert: { active: false, triggered_price: 601 } });
    expect(apns).toHaveBeenCalledTimes(1);
    respond = (t) => (/SELECT \* FROM price_alerts/.test(t) ? [{ ...row, active: false }] : []);
    const again = await (await alerts.PATCH(req("/api/price-alerts", "PATCH", { id: "a1", mark_triggered: true, triggered_price: 602 }))).json();
    expect(again.apns_sent).toBe(false); expect(apns).toHaveBeenCalledTimes(1);
    respond = (t) => (/UPDATE price_alerts/.test(t) ? [{ ...row, active: false }] : []);
    expect((await (await alerts.PATCH(req("/api/price-alerts", "PATCH", { id: "a1", active: false }))).json()).alert.active).toBe(false);
    expect((await alerts.PATCH(req("/api/price-alerts", "PATCH", { id: "a1" }))).status).toBe(400);
    respond = (t) => (/DELETE/.test(t) ? [{ id: "a1" }] : []);
    expect(await (await alerts.DELETE(req("/api/price-alerts?id=a1", "DELETE"))).json()).toEqual({ ok: true, deleted: "a1" });
    respond = () => [];
    expect((await alerts.DELETE(req("/api/price-alerts?id=nope", "DELETE"))).status).toBe(404);
    expect(await ensurePriceAlertsSchema()).toBe(false);
  });
});
