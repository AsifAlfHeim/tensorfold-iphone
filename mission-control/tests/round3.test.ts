import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Tagged-template recorder; `respond` picks rows per query text. No real DB or network is touched.
const calls: { text: string; values: unknown[] }[] = [];
let respond: (text: string, values: unknown[]) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    return Promise.resolve(respond(text, values));
  },
}));

import { makeSession, signBody } from "@/lib/auth";
import { normalizeList, normalizeSymbols, parseBriefBody } from "@/lib/briefs";
import { parseControlBody, rerollPending } from "@/lib/control";
import { DAILY_BRIEFS_DDL, DAILY_CONTROL_DDL, ensureBriefsSchema, ensureControlSchema } from "@/lib/migrate";
import { todayEt } from "@/lib/http";
import { buildPositions, buildShadow, toSnapshot } from "@/lib/tickerDetail";
import * as ticker from "@/app/api/ticker/[symbol]/route";
import * as briefs from "@/app/api/briefs/route";
import * as control from "@/app/api/control/route";

const KEY = "ingest-key";
const req = (url: string, method = "GET", body?: unknown, headers: Record<string, string> = { authorization: `Bearer ${KEY}` }) =>
  new Request(`https://alena.example.com${url}`, {
    method, headers: { "content-type": "application/json", ...headers },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
const find = (re: RegExp) => calls.filter((c) => re.test(c.text));
const params = (symbol: string) => ({ params: Promise.resolve({ symbol }) });

beforeEach(() => {
  calls.length = 0; respond = () => [];
  process.env.INGEST_API_KEY = KEY; process.env.SESSION_SECRET = "sess";
  delete process.env.INGEST_HMAC_SECRET; delete process.env.BROKERAGE_REROLL_WEBHOOK_URL;
});
afterEach(() => vi.unstubAllGlobals());

describe("migrations", () => {
  it("defines idempotent daily_briefs / daily_control DDL and no-ops on mocked sql", async () => {
    expect(DAILY_BRIEFS_DDL[0]).toMatch(/CREATE TABLE IF NOT EXISTS daily_briefs[\s\S]*UNIQUE \(brief_date, type\)/);
    expect(DAILY_BRIEFS_DDL[0]).toMatch(/CHECK \(type IN \('pre_market', 'post_close'\)\)/);
    expect(DAILY_CONTROL_DDL[0]).toMatch(/CREATE TABLE IF NOT EXISTS daily_control[\s\S]*trading_date DATE PRIMARY KEY/);
    expect(await ensureBriefsSchema()).toBe(false);
    expect(await ensureControlSchema()).toBe(false);
  });
});

describe("GET /api/ticker/[symbol]", () => {
  const snap = { symbol: "NVDA", price: "130.5", day_change: "2.5", day_change_pct: 1.95, day_high: "131", day_low: "127", volume: "50000000",
    rvol: 1.4, atr: "3.2", rsi_14: 61, macd: { line: 1.2, signal: 0.9, histogram: 0.3 }, trend_strength: 28, vwap: "129.9",
    ema9: "129", ema20: "128", orb_high: "130", orb_low: "128.2", key_levels: { support: [128, "127"], resistance: [132] }, updated_at: "2026-12-24T15:00:00Z" };

  it("rejects unauthenticated and invalid symbols", async () => {
    expect((await ticker.GET(req("/api/ticker/NVDA", "GET", undefined, {}), params("NVDA"))).status).toBe(401);
    const r = await ticker.GET(req("/api/ticker/bad$$"), params("bad$$"));
    expect(r.status).toBe(400);
    expect((await ticker.GET(req("/api/ticker/TOOLONGSYMBOL1"), params("TOOLONGSYMBOL1"))).status).toBe(400);
    expect(calls.length).toBe(0);
  });

  it("uppercases, maps snapshot, and aggregates news/shadow/positions for a custom watchlist symbol", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-12-28T15:00:00Z") }); // DTE is derived from leg expiry
    respond = (t) => {
      if (/FROM market_snapshots/.test(t)) return [snap];
      if (/FROM watchlist_symbols/.test(t)) return [{ symbol: "NVDA", core: false }];
      if (/FROM news_catalysts/.test(t)) return [{ id: 7, symbol: "NVDA", headline: "NVDA beats", source: "Reuters", url: "https://x.test/a",
        published_at: "2026-12-24T13:00:00Z", score: 0.8, predicted_move_pct: 3.1, confidence: 0.7, scored_by: "deepseek", rationale: "Data center beat" }];
      if (/FROM shadow_trades/.test(t)) return [
        { strategy_id: "orb:nvda", symbol: "NVDA", name: "ORB", parked: true, pnl: "50", closed_at: "2026-12-20T15:00:00Z" },
        { strategy_id: "orb:nvda", symbol: "NVDA", name: "ORB", parked: true, pnl: "-20", closed_at: "2026-12-21T15:00:00Z" },
        { strategy_id: "vwap:nvda", symbol: "NVDA", name: "VWAP", parked: false, pnl: "10", closed_at: "2026-12-22T15:00:00Z" },
        { strategy_id: "vwap:nvda", symbol: "NVDA", name: "VWAP", parked: false, pnl: null, closed_at: null }];
      if (/FROM position_monitors/.test(t)) return [{ id: 1, symbol: "NVDA", side: "long", qty: "10", avg_entry: "125", status: "open",
        instrument_type: "equity", legs: [], target_price: "140", stop_price: "120", live_pnl: "55" }];
      if (/FROM portfolio_snapshots/.test(t)) return [{ meta: { open_positions: [
        { symbol: "NVDA", side: "long", qty: 10, entry_price: 125 }, // duplicate of monitor row
        { underlying: "NVDA", strategy_name: "Bull Call Spread", net_debit_credit: -2.1, net_type: "debit", dte: 3, live_pnl: 40,
          legs: [{ strike: 130, expiry: "2026-12-31", option_type: "call", side: "buy", qty: 1, entry_price: 3.5 },
                 { strike: 135, expiry: "2026-12-31", option_type: "call", side: "sell", qty: 1, entry_price: 1.4 }] },
        { symbol: "AAPL", side: "long", qty: 5, entry_price: 200 }] } }];
      return [];
    };
    // Pin the clock after hours so the 60s market-hours staleness fallback never hits the network.
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(new Date("2026-12-28T22:00:00Z"));
    const res = await ticker.GET(req("/api/ticker/nvda"), params("nvda")).finally(() => vi.useRealTimers());
    expect(res.status).toBe(200);
    const j = await res.json();
    expect(j.symbol).toBe("NVDA");
    expect(j.in_watchlist).toBe(true);
    expect(j.is_core).toBe(false);
    expect(j.snapshot).toMatchObject({ symbol: "NVDA", price: 130.5, prev_close: 128, open: null, day_high: 131, volume: 50000000,
      macd: 1.2, macd_signal: 0.9, macd_hist: 0.3, support: [128, 127], resistance: [132], rsi_14: 61 });
    expect(j.news).toHaveLength(1);
    expect(j.news[0]).toMatchObject({ id: 7, title: "NVDA beats", sentiment: "bullish", impact_score: 0.8, symbols: ["NVDA"],
      predicted_impact: { move_pct: 3.1, confidence: 0.7, scored_by: "deepseek" } });
    expect(j.shadow.total_trades).toBe(3);
    expect(j.shadow.total_pnl).toBe(40);
    expect(j.shadow.strategies[0]).toMatchObject({ strategy: "ORB", trades: 2, wins: 1, losses: 1, win_rate: 50, total_pnl: 30, avg_pnl: 15, profit_factor: 2.5, status: "parked" });
    expect(j.shadow.strategies[1]).toMatchObject({ strategy: "VWAP", status: "live", trades: 1 });
    expect(j.positions).toHaveLength(2);
    expect(j.positions[0]).toMatchObject({ symbol: "NVDA", entry_price: 125, target_price: 140, stop_price: 120, unrealized_pnl: 55, is_option: false, source: "monitor" });
    expect(j.positions[1]).toMatchObject({ underlying: "NVDA", strategy: "Bull Call Spread", net_type: "debit", dte: 3, unrealized_pnl: 40, is_option: true, source: "brokerage" });
    expect(j.positions[1].legs).toHaveLength(2);
    expect(find(/FROM market_snapshots/)[0].values).toContain("NVDA");
    vi.useRealTimers();
  });

  it("core symbols are always in_watchlist and empty data stays honest", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => { throw new Error("offline"); })); // live-quote fallback unavailable -> no fabricated snapshot
    const j = await (await ticker.GET(req("/api/ticker/spy"), params("spy"))).json();
    expect(j).toMatchObject({ symbol: "SPY", in_watchlist: true, is_core: true, snapshot: null, news: [], positions: [] });
    expect(j.shadow).toEqual({ symbol: "SPY", strategies: [], total_trades: 0, total_pnl: 0, win_rate: null });
    const k = await (await ticker.GET(req("/api/ticker/TSLA"), params("TSLA"))).json();
    expect(k).toMatchObject({ in_watchlist: false, is_core: false });
    vi.unstubAllGlobals();
  });

  it("accepts a dashboard session cookie and pure helpers ignore other symbols", async () => {
    const r = await ticker.GET(req("/api/ticker/QQQ", "GET", undefined, { cookie: `mc_session=${makeSession()}` }), params("QQQ"));
    expect(r.status).toBe(200);
    expect(toSnapshot(null)).toBeNull();
    expect(buildShadow("SPY", [{ strategy_id: "x:vix", symbol: "SPY", pnl: 5, closed_at: "2026-01-01" }]).strategies).toEqual([]);
    expect(buildPositions("SPY", [{ symbol: "QQQ", side: "long", qty: 1, avg_entry: 1, status: "open" }], [])).toEqual([]);
    expect(buildPositions("SPY", [{ symbol: "SPY", side: "long", qty: 1, avg_entry: 1, status: "closed" }], [])).toEqual([]);
  });
});

describe("briefs", () => {
  it("normalizes string or array bullets/lessons/focus_symbols", () => {
    expect(normalizeList("- CPI 8:30\n\n* FOMC minutes ")).toEqual(["CPI 8:30", "FOMC minutes"]);
    expect(normalizeList(["a", " ", "b", 3])).toEqual(["a", "b"]);
    expect(normalizeList(null)).toEqual([]);
    expect(normalizeSymbols("nvda, tsla NVDA;spy")).toEqual(["NVDA", "TSLA", "SPY"]);
    expect(normalizeSymbols(["aapl", "AAPL", "$$", "msft"])).toEqual(["AAPL", "MSFT"]);
    const p = parseBriefBody({ type: "pre_market" }, new Date("2026-12-24T14:00:00Z"));
    expect(p).toMatchObject({ date: "2026-12-24", title: "Pre-Market Game Plan", summary: "", bullets: [], metrics: {}, source: "brokerage_manager" });
    expect(parseBriefBody({ type: "intraday" })).toMatch(/type/);
    expect(parseBriefBody({ type: "post_close", date: "12/24/2026" })).toMatch(/date/);
    expect(parseBriefBody({ type: "post_close", metrics: [1] })).toMatch(/metrics/);
  });

  it("POST enforces ingest auth (session cookie is rejected)", async () => {
    const body = { type: "pre_market", title: "Plan" };
    expect((await briefs.POST(req("/api/briefs", "POST", body, {}))).status).toBe(401);
    expect((await briefs.POST(req("/api/briefs", "POST", body, { cookie: `mc_session=${makeSession()}` }))).status).toBe(401);
    expect((await briefs.POST(req("/api/briefs", "POST", body, { authorization: "Bearer nope" }))).status).toBe(401);
    expect(calls.length).toBe(0);
  });

  it("POST upserts on (brief_date, type) with normalized JSON (Bearer and HMAC)", async () => {
    respond = (t) => (/INSERT INTO daily_briefs/.test(t) ? [{ id: 3, date: "2026-12-24", type: "pre_market", title: "Plan", regime: "risk_on",
      summary: "Gap up", bullets: ["CPI"], focus_symbols: ["NVDA", "TSLA"], metrics: { vix: 14.2 }, lessons: [], source: "brokerage_manager",
      created_at: "2026-12-24T14:00:00Z", updated_at: "2026-12-24T14:00:00Z" }] : []);
    const body = { date: "2026-12-24", type: "pre_market", title: "Plan", regime: "risk_on", summary: "Gap up", bullets: "CPI",
      focus_symbols: "nvda, tsla, NVDA", metrics: { vix: 14.2 } };
    const res = await briefs.POST(req("/api/briefs", "POST", body));
    expect(res.status).toBe(200);
    const j = await res.json();
    expect(j.ok).toBe(true);
    expect(j.brief).toMatchObject({ id: 3, date: "2026-12-24", type: "pre_market", focus_symbols: ["NVDA", "TSLA"], bullets: ["CPI"], metrics: { vix: 14.2 } });
    const ins = find(/INSERT INTO daily_briefs/)[0];
    expect(ins.text).toMatch(/ON CONFLICT \(brief_date, type\) DO UPDATE/);
    expect(ins.values).toContain(JSON.stringify(["NVDA", "TSLA"]));
    expect(ins.values).toContain(JSON.stringify(["CPI"]));

    process.env.INGEST_HMAC_SECRET = "hsec";
    const raw = JSON.stringify({ type: "post_close", lessons: ["Size down"], metrics: { realized_pnl: 120 } });
    const h = await briefs.POST(req("/api/briefs", "POST", raw, { "x-signature": signBody("hsec", raw) }));
    expect(h.status).toBe(200);
    const last = find(/INSERT INTO daily_briefs/)[1];
    expect(last.values[0]).toBe(todayEt());
    expect(last.values).toContain("post_close");
    expect((await briefs.POST(req("/api/briefs", "POST", { type: "nope" }))).status).toBe(400);
    expect((await briefs.POST(req("/api/briefs", "POST", "{bad"))).status).toBe(400);
  });

  it("GET returns latest_pre_market / latest_post_close and history; empty is honest", async () => {
    expect((await briefs.GET(req("/api/briefs", "GET", undefined, {}))).status).toBe(401);
    const empty = await (await briefs.GET(req("/api/briefs"))).json();
    expect(empty).toEqual({ latest_pre_market: null, latest_post_close: null, briefs: [] });

    const rows = [
      { id: 4, date: "2026-12-24", type: "post_close", title: "Replay", summary: "", bullets: "[]", focus_symbols: "[]", metrics: '{"realized_pnl":80}', lessons: '["Wait for ORB"]' },
      { id: 3, date: "2026-12-24", type: "pre_market", title: "Plan", summary: "s", bullets: ["a"], focus_symbols: ["NVDA"], metrics: {}, lessons: [] },
      { id: 1, date: "2026-12-23", type: "pre_market", title: "Old", summary: "", bullets: [], focus_symbols: [], metrics: {}, lessons: [] },
    ];
    respond = (t) => /type = 'pre_market'/.test(t) ? [rows[1]] : /type = 'post_close'/.test(t) ? [rows[0]] : /FROM daily_briefs/.test(t) ? rows : [];
    calls.length = 0;
    const j = await (await briefs.GET(req("/api/briefs?limit=5"))).json();
    expect(j.briefs).toHaveLength(3);
    expect(j.latest_pre_market).toMatchObject({ id: 3, date: "2026-12-24", focus_symbols: ["NVDA"] });
    expect(j.latest_post_close).toMatchObject({ id: 4, metrics: { realized_pnl: 80 }, lessons: ["Wait for ORB"] });
    expect(Object.keys(j.briefs[0]).sort()).toEqual(["bullets", "created_at", "date", "focus_symbols", "id", "lessons", "metrics", "regime", "source", "summary", "title", "type", "updated_at"]);
    expect(find(/FROM daily_briefs/)[0].values).toContain(5);

    calls.length = 0;
    await briefs.GET(req("/api/briefs?date=2026-12-23&type=pre_market"));
    expect(find(/FROM daily_briefs/)[0].values).toEqual(expect.arrayContaining(["2026-12-23", "pre_market"]));
    expect((await briefs.GET(req("/api/briefs?date=yesterday"))).status).toBe(400);
    expect((await briefs.GET(req("/api/briefs?type=x"))).status).toBe(400);
  });
});

describe("control", () => {
  const row = (o: Record<string, unknown> = {}) => ({ trading_date: "2026-12-24", paused_new_entries: false, risk_preference: "standard", note: null,
    reroll_requested_at: null, reroll_acknowledged_at: null, updated_by: null, updated_at: "2026-12-24T14:00:00Z", ...o });

  it("reroll pending logic and body validation", () => {
    expect(rerollPending(null, null)).toBe(false);
    expect(rerollPending("2026-12-24T14:00:00Z", null)).toBe(true);
    expect(rerollPending("2026-12-24T14:00:00Z", "2026-12-24T14:01:00Z")).toBe(false);
    expect(rerollPending("2026-12-24T14:05:00Z", "2026-12-24T14:01:00Z")).toBe(true);
    expect(parseControlBody({ risk_preference: "yolo" })).toMatch(/risk_preference/);
    expect(parseControlBody({ paused_new_entries: "yes" })).toMatch(/paused/);
    expect(parseControlBody({ date: "2026-13-45x" })).toMatch(/date/);
    expect(parseControlBody({}, new Date("2026-12-24T03:00:00Z"))).toMatchObject({ date: "2026-12-23", has_note: false, reroll_plan: false });
  });

  it("GET returns clean defaults when no row exists and requires auth", async () => {
    expect((await control.GET(req("/api/control", "GET", undefined, {}))).status).toBe(401);
    const j = await (await control.GET(req("/api/control?date=2026-12-24"))).json();
    expect(j).toEqual({ trading_date: "2026-12-24", paused_new_entries: false, risk_preference: "standard", note: null,
      reroll_requested_at: null, reroll_acknowledged_at: null, reroll_pending: false, updated_by: null, updated_at: null });
    const d = await (await control.GET(req("/api/control", "GET", undefined, { cookie: `mc_session=${makeSession()}` }))).json();
    expect(d.trading_date).toBe(todayEt());
    expect((await control.GET(req("/api/control?date=nope"))).status).toBe(400);
  });

  it("GET reports reroll_pending from stored timestamps", async () => {
    respond = (t) => (/FROM daily_control/.test(t) ? [row({ paused_new_entries: true, risk_preference: "aggressive", reroll_requested_at: "2026-12-24T14:00:00Z" })] : []);
    const j = await (await control.GET(req("/api/control?date=2026-12-24"))).json();
    expect(j).toMatchObject({ paused_new_entries: true, risk_preference: "aggressive", reroll_pending: true });
  });

  it("POST supports partial updates via session cookie and Bearer; rejects bad risk_preference", async () => {
    expect((await control.POST(req("/api/control", "POST", { paused_new_entries: true }, {}))).status).toBe(401);
    expect((await control.POST(req("/api/control", "POST", { risk_preference: "yolo" }))).status).toBe(400);
    expect(calls.length).toBe(0);
    respond = (t) => (/INSERT INTO daily_control/.test(t) ? [row({ paused_new_entries: true })] : []);
    const r = await control.POST(req("/api/control", "POST", { date: "2026-12-24", paused_new_entries: true }, { cookie: `mc_session=${makeSession()}` }));
    expect(r.status).toBe(200);
    const j = await r.json();
    expect(j).toMatchObject({ ok: true, webhook_dispatched: false, control: { paused_new_entries: true, risk_preference: "standard" } });
    const ins = find(/INSERT INTO daily_control/)[0];
    expect(ins.text).toMatch(/ON CONFLICT \(trading_date\) DO UPDATE/);
    expect(ins.text).toMatch(/COALESCE\(\?::text, daily_control.risk_preference\)/);
    expect(ins.values.slice(0, 3)).toEqual(["2026-12-24", true, null]);

    respond = (t) => (/INSERT INTO daily_control/.test(t) ? [row({ risk_preference: "conservative", note: "FOMC day" })] : []);
    const b = await (await control.POST(req("/api/control", "POST", { risk_preference: "conservative", note: "FOMC day", updated_by: "grok" }))).json();
    expect(b.control).toMatchObject({ risk_preference: "conservative", note: "FOMC day" });
    const v = find(/INSERT INTO daily_control/)[1].values;
    expect(v).toEqual(expect.arrayContaining(["conservative", "FOMC day", "grok"]));
  });

  it("reroll_plan sets pending and fires a fail-open webhook; ack_reroll clears pending", async () => {
    process.env.BROKERAGE_REROLL_WEBHOOK_URL = "https://brokerage.test/reroll";
    const fetchMock = vi.fn(async () => new Response("{}", { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    respond = (t) => (/INSERT INTO daily_control/.test(t) ? [row({ reroll_requested_at: "2026-12-24T14:00:00Z" })] : []);
    const j = await (await control.POST(req("/api/control", "POST", { date: "2026-12-24", reroll_plan: true }))).json();
    expect(j).toMatchObject({ ok: true, webhook_dispatched: true, control: { reroll_pending: true, reroll_acknowledged_at: null } });
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe("https://brokerage.test/reroll");
    expect(JSON.parse(String(init.body))).toMatchObject({ event_type: "reroll_plan", trading_date: "2026-12-24" });
    expect(init.signal).toBeDefined();

    vi.stubGlobal("fetch", vi.fn(async () => { throw new Error("down"); }));
    const f = await (await control.POST(req("/api/control", "POST", { reroll_plan: true }))).json();
    expect(f).toMatchObject({ ok: true, webhook_dispatched: false });

    respond = (t) => (/INSERT INTO daily_control/.test(t) ? [row({ reroll_requested_at: "2026-12-24T14:00:00Z", reroll_acknowledged_at: "2026-12-24T14:02:00Z" })] : []);
    const a = await (await control.POST(req("/api/control", "POST", { ack_reroll: true }))).json();
    expect(a).toMatchObject({ webhook_dispatched: false, control: { reroll_pending: false } });
    const ackVals = find(/INSERT INTO daily_control/).at(-1)!.values;
    expect(ackVals).toEqual(expect.arrayContaining([false, true]));
  });

  it("no webhook URL means no dispatch", async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    const j = await (await control.POST(req("/api/control", "POST", { reroll_plan: true }))).json();
    expect(j.webhook_dispatched).toBe(false);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
