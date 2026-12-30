import { beforeEach, describe, expect, it, vi } from "vitest";

// Tagged-template recorder; `respond` picks rows per query text. No real DB or network is touched.
const calls: { text: string; values: unknown[] }[] = [];
let respond: (text: string, values: unknown[]) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    if (strings[0].includes("INSERT INTO market_snapshots")) return Promise.resolve([{ symbol: values[0] }]);
    return Promise.resolve(respond(text, values));
  },
}));
vi.mock("@/lib/apns", async (orig) => ({
  ...(await orig<typeof import("@/lib/apns")>()),
  sendApnsAlert: vi.fn(async () => ({ configured: false, sent: 0, failed: 0, devices: 0, pruned: 0 })),
}));

const KEY = "ingest-key";
const req = (url: string, method = "GET", body?: unknown, auth = `Bearer ${KEY}`) =>
  new Request(`https://alena.example.com${url}`, {
    method, headers: { authorization: auth, "content-type": "application/json" },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
const find = (re: RegExp) => calls.filter((c) => re.test(c.text));

beforeEach(() => {
  calls.length = 0; respond = () => [];
  process.env.INGEST_API_KEY = KEY;
  delete process.env.INGEST_HMAC_SECRET;
  vi.unstubAllGlobals();
});

describe("migrations", () => {
  it("adds round-1 tables and thought_process columns without destructive DDL", async () => {
    const m = await import("@/lib/migrate");
    const all = [...m.MARKET_BARS_DDL, ...m.PORTFOLIO_HISTORY_DDL, ...m.DECISIONS_DDL, ...m.PORTFOLIO_DDL, ...m.POSITIONS_DDL].join("\n");
    expect(all).toMatch(/CREATE TABLE IF NOT EXISTS market_bars/);
    expect(all).toMatch(/UNIQUE \(symbol, timeframe, ts\)/);
    expect(all).toMatch(/CREATE TABLE IF NOT EXISTS portfolio_history/);
    expect(all).toMatch(/CREATE TABLE IF NOT EXISTS trade_decisions/);
    expect(all).toMatch(/ALTER TABLE portfolio_trades ADD COLUMN IF NOT EXISTS thought_process JSONB/);
    expect(all).toMatch(/ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS thought_process JSONB/);
    expect(all).not.toMatch(/DROP|TRUNCATE|DELETE/i);
    expect(await m.ensureMarketBarsSchema()).toBe(false); // mock lacks .query => no-op
    expect(typeof m.ensurePortfolioHistorySchema).toBe("function");
    expect(typeof m.ensureDecisionsSchema).toBe("function");
  });
});

describe("market bars math", () => {
  it("computes EMA, RSI, VWAP and ATR", async () => {
    const { ema, rsi, vwap, withIndicators, atr } = await import("@/lib/marketBars");
    expect(ema([1, 2, 3], 3)).toEqual([null, null, 2]);
    const e = ema([1, 2, 3, 4], 3);
    expect(e[3]).toBeCloseTo(3); // 4*0.5 + 2*0.5
    const up = Array.from({ length: 20 }, (_, i) => i + 1);
    expect(rsi(up)[14]).toBe(100);
    expect(rsi(up)[13]).toBeNull();
    const flat = Array.from({ length: 20 }, () => 5);
    expect(rsi(flat)[19]).toBe(50);
    const t = "2026-12-24T15:00:00Z";
    const v = vwap([{ ts: t, high: 12, low: 8, close: 10, volume: 100 }, { ts: "2026-12-24T15:05:00Z", high: 22, low: 18, close: 20, volume: 300 }]);
    expect(v[0]).toBe(10); expect(v[1]).toBe(17.5);
    // resets across sessions
    const v2 = vwap([{ ts: "2026-12-23T15:00:00Z", high: 10, low: 10, close: 10, volume: 1 }, { ts: t, high: 20, low: 20, close: 20, volume: 1 }]);
    expect(v2[1]).toBe(20);
    const bars = withIndicators(up.map((c, i) => ({ ts: new Date(Date.UTC(2026, 11, 24, 15, i * 5)).toISOString(), open: c, high: c + 1, low: c - 1, close: c, volume: 10 })), "5m");
    expect(bars[19].ema9).not.toBeNull(); expect(bars[19].ema20).toBeCloseTo(10.5); expect(bars[19].rsi14).toBe(100);
    expect(atr(bars)).toBe(2);
  });

  it("parses Yahoo responses, maps VIX and ranges", async () => {
    const { parseYahoo, yahooUrl, yahooSymbol, RANGE_TIMEFRAME, parseRange } = await import("@/lib/marketBars");
    expect(yahooSymbol("vix")).toBe("^VIX");
    expect(yahooUrl("VIX", "1d")).toBe("https://query1.finance.yahoo.com/v8/finance/chart/%5EVIX?range=1d&interval=5m&includePrePost=true");
    expect(yahooUrl("SPY", "1m")).toContain("range=1mo&interval=1d");
    expect(RANGE_TIMEFRAME).toEqual({ "1d": "5m", "5d": "15m", "1m": "1d" });
    expect(parseRange(null)).toBe("1d"); expect(parseRange("1y")).toBeNull();
    const out = parseYahoo({ chart: { result: [{ timestamp: [1, 2], indicators: { quote: [{ open: [1, null], high: [2, 3], low: [0.5, 1], close: [1.5, 2], volume: [100, 5] }] } }] } });
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ open: 1, high: 2, low: 0.5, close: 1.5, volume: 100 });
  });
});

const yahooJson = (n = 30) => {
  const base = Math.floor(Date.UTC(2026, 11, 24, 14, 30) / 1000);
  const ts = Array.from({ length: n }, (_, i) => base + i * 300);
  const c = ts.map((_, i) => 600 + i * 0.1);
  return { chart: { result: [{ timestamp: ts, indicators: { quote: [{ open: c, high: c.map((x) => x + 0.2), low: c.map((x) => x - 0.2), close: c, volume: c.map(() => 1000) }] } }] } };
};

describe("GET/POST /api/market/bars", () => {
  it("auto-fetches from Yahoo when Neon is empty, caches, and returns overlays + stats", async () => {
    const fetchMock = vi.fn(async (_url: string, init?: RequestInit) => new Response(JSON.stringify(yahooJson()), { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    respond = (t) => t.includes("FROM market_snapshots") ? [{ symbol: "SPY", price: 603.5, orb_high: 601, orb_low: 600.2, rvol: 1.4, atr: 2.1,
      key_levels: { support: [599], resistance: [605] }, day_change: 1.5, day_change_pct: 0.25 }]
      : t.includes("FROM position_monitors") ? [{ symbol: "SPY", side: "long", avg_entry: 600.5, target_price: 604, stop_price: 599.5, strategy_name: "ORB" }] : [];
    const { GET } = await import("@/app/api/market/bars/route");
    const res = await GET(req("/api/market/bars"));
    expect(res.status).toBe(200);
    const j = await res.json();
    expect(fetchMock.mock.calls[0][0]).toContain("/chart/SPY?range=1d&interval=5m");
    expect((fetchMock.mock.calls[0][1] as RequestInit).headers).toMatchObject({ "User-Agent": expect.stringContaining("Mozilla") });
    expect(j).toMatchObject({ symbol: "SPY", range: "1d", timeframe: "5m", source: "yahoo" });
    expect(j.bars).toHaveLength(30);
    expect(j.bars[29]).toHaveProperty("vwap"); expect(j.bars[29].ema20).not.toBeNull(); expect(j.bars[29].rsi14).not.toBeNull();
    expect(j.overlays).toEqual({ orb_high: 601, orb_low: 600.2, support: [599], resistance: [605],
      position: { entry: 600.5, target: 604, stop: 599.5, side: "long", strategy_name: "ORB" } });
    expect(j.stats).toMatchObject({ price: 603.5, day_change: 1.5, day_change_pct: 0.25, rvol: 1.4, atr: 2.1 });
    expect(j.stats.day_high).toBeGreaterThan(j.stats.day_low);
    expect(find(/INSERT INTO market_bars/)).toHaveLength(30);
  });

  it("serves cached Neon bars without hitting Yahoo, and validates params", async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    // Pin to a post-market bar so the cache-freshness check is not calendar-dependent.
    vi.useFakeTimers({ toFake: ["Date"] }); vi.setSystemTime(new Date("2026-12-16T22:00:00Z"));
    respond = (t) => t.includes("FROM market_bars") ? [{ ts: new Date().toISOString(), open: "1", high: "2", low: "0.5", close: "1.5", volume: "10", vwap: "1.3", ema9: null, ema20: null, rsi14: null }] : [];
    const { GET } = await import("@/app/api/market/bars/route");
    const j = await (await GET(req("/api/market/bars?symbol=qqq&range=5d"))).json();
    expect(j).toMatchObject({ symbol: "QQQ", timeframe: "15m", source: "neon", overlays: { position: null } });
    expect(j.bars[0]).toMatchObject({ close: 1.5, vwap: 1.3 });
    expect(fetchMock).not.toHaveBeenCalled();
    expect((await GET(req("/api/market/bars?range=1y"))).status).toBe(400);
    expect((await GET(req("/api/market/bars", "GET", undefined, "")))).toHaveProperty("status", 401);
    vi.useRealTimers();
  });

  it("degrades gracefully when Yahoo fails", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("nope", { status: 503 })));
    const { GET } = await import("@/app/api/market/bars/route");
    const j = await (await GET(req("/api/market/bars?symbol=VIX&range=1m"))).json();
    expect(j).toMatchObject({ symbol: "VIX", timeframe: "1d", source: "none", bars: [] });
  });

  it("POST upserts bars in both body shapes with auth + validation", async () => {
    const { POST } = await import("@/app/api/market/bars/route");
    expect((await POST(req("/api/market/bars", "POST", { symbol: "SPY", bars: [] }, "Bearer bad"))).status).toBe(401);
    expect((await POST(req("/api/market/bars", "POST", { symbol: "SPY", bars: [{ ts: "x", open: 1, high: 1, low: 1, close: 1 }] }))).status).toBe(400);
    expect(calls).toHaveLength(0);
    const r1 = await POST(req("/api/market/bars", "POST", { symbol: "spy", bars: [{ ts: "2026-12-24T15:00:00Z", open: 1, high: 2, low: 0.5, close: 1.5, volume: 10 }] }));
    expect(await r1.json()).toEqual({ ok: true, bars_upserted: 1 });
    expect(calls[0].values.slice(0, 2)).toEqual(["SPY", "5m"]);
    const r2 = await POST(req("/api/market/bars", "POST", { bars: [{ symbol: "QQQ", timeframe: "15m", ts: "2026-12-24T15:00:00Z", open: 1, high: 2, low: 0.5, close: 1.5 }] }));
    expect((await r2.json()).bars_upserted).toBe(1);
    expect(calls[1].values.slice(0, 2)).toEqual(["QQQ", "15m"]);
  });

  it("POST /api/market accepts optional bars and stays backward-compatible", async () => {
    const { POST } = await import("@/app/api/market/route");
    expect(await (await POST(req("/api/market", "POST", { symbol: "SPY", price: 600 }))).json()).toEqual({ ok: true, upserted: 1 });
    calls.length = 0;
    const j = await (await POST(req("/api/market", "POST", { symbol: "SPY", price: 600, bars: [{ ts: "2026-12-24T15:00:00Z", open: 1, high: 2, low: 0.5, close: 1.5 }] }))).json();
    expect(j).toEqual({ ok: true, upserted: 1, bars_upserted: 1 });
    calls.length = 0;
    const j2 = await (await POST(req("/api/market", "POST", { symbol: "SPY", bars: [{ ts: "2026-12-24T15:00:00Z", open: 1, high: 2, low: 0.5, close: 1.5 }] }))).json();
    expect(j2).toEqual({ ok: true, upserted: 0, bars_upserted: 1 });
    expect(find(/market_snapshots/)).toHaveLength(0);
  });
});

describe("portfolio history", () => {
  const acct = { account_mask: "••••0642", total_equity: 254.09, cash: 254.09, buying_power: 254.09 };

  it("every POST /api/portfolio appends a history row", async () => {
    respond = (t) => (t.includes("INSERT INTO portfolio_snapshots") ? [{ id: 7 }] : []);
    const { POST } = await import("@/app/api/portfolio/route");
    const j = await (await POST(req("/api/portfolio", "POST", { account: { ...acct, day_realized_pnl: 1, day_unrealized_pnl: 2 } }))).json();
    expect(j).toMatchObject({ ok: true, snapshot: true, snapshot_id: 7, trades_upserted: 0 });
    expect(j).not.toHaveProperty("decisions_upserted");
    const h = find(/INSERT INTO portfolio_history/);
    expect(h).toHaveLength(1);
    expect(h[0].values).toEqual([null, "••••0642", 254.09, 254.09, 254.09, 3, 0]);
  });

  it("shows one point at the account's own sync time when history is empty, without writing on GET", async () => {
    respond = (t) => (t.includes("FROM portfolio_snapshots") ? [{ id: 1, ...acct, day_realized_pnl: 0, day_unrealized_pnl: 0, updated_at: "2026-12-26T20:00:00Z" }] : []);
    const { GET } = await import("@/app/api/portfolio/history/route");
    const j = await (await GET(req("/api/portfolio/history"))).json();
    expect(j).toMatchObject({ range: "all", account_mask: "••••0642", start_equity: 254.09, end_equity: 254.09, total_return_usd: 0, total_return_pct: 0 });
    expect(j.points).toHaveLength(1);
    expect(j.milestones).toEqual([
      { label: "$1,000 milestone", value: 1000, risk_label: "$1K milestone" },
      { label: "$5,000 (preservation tier)", value: 5000, risk_label: "2-5% preservation" },
    ]);
    expect(j.points[0].recorded_at).toBe("2026-12-26T20:00:00.000Z");
    expect(find(/INSERT|UPDATE|DELETE/)).toHaveLength(0);
  });

  it("returns empty curve with no account, computes returns from points, validates range", async () => {
    const { GET } = await import("@/app/api/portfolio/history/route");
    expect((await (await GET(req("/api/portfolio/history"))).json()).points).toEqual([]);
    expect(find(/INSERT/)).toHaveLength(0);
    respond = (t) => (t.includes("FROM portfolio_history WHERE") ? [
      { id: 1, recorded_at: "2026-12-26T15:00:00Z", account_mask: "x", total_equity: "200", cash: "200", buying_power: "200", day_pnl: "0", total_pnl: "0" },
      { id: 2, recorded_at: "2026-12-26T16:00:00Z", account_mask: "x", total_equity: "250", cash: "50", buying_power: "50", day_pnl: "50", total_pnl: "50" },
    ] : []);
    const j = await (await GET(req("/api/portfolio/history?range=1w"))).json();
    expect(j).toMatchObject({ range: "1w", start_equity: 200, end_equity: 250, total_return_usd: 50, total_return_pct: 25 });
    expect((await GET(req("/api/portfolio/history?range=5y"))).status).toBe(400);
  });
});

describe("decisions", () => {
  it("normalizes triggers, aliases and generates ids", async () => {
    const { normalizeTriggers, parseDecision, parseThoughtProcess } = await import("@/lib/decisions");
    expect(normalizeTriggers("VWAP reclaim, ORB break")).toEqual(["VWAP reclaim", "ORB break"]);
    expect(normalizeTriggers(["a", " b ", ""])).toEqual(["a", "b"]);
    expect(normalizeTriggers(undefined)).toEqual([]);
    const d = parseDecision({ symbol: "spy", action: "Skipped", rationale: "chop", technical_triggers: "RSI 72" }, 0);
    expect(d).toMatchObject({ symbol: "SPY", action: "skip", technical_triggers: ["RSI 72"], risk_math: {} });
    expect(typeof (d as { id: string }).id).toBe("string");
    expect(parseDecision({ symbol: "SPY", action: "hodl", rationale: "x" }, 0)).toMatch(/enter\|trim\|exit\|skip/);
    expect(parseDecision({ symbol: "SPY", action: "enter" }, 0)).toMatch(/rationale/);
    expect(parseThoughtProcess({ reasoning: { strategy: "ORB", technical_triggers: "a,b" } })).toEqual({ strategy: "ORB", technical_triggers: ["a", "b"] });
    expect(parseThoughtProcess({})).toBeNull();
  });

  it("POST accepts single, {decisions}, and array bodies", async () => {
    const { POST } = await import("@/app/api/decisions/route");
    const one = { id: "d1", symbol: "SPY", action: "enter", rationale: "ORB break", risk_math: { risk_usd: 25, rr: 2 } };
    expect((await POST(req("/api/decisions", "POST", one, "Bearer x"))).status).toBe(401);
    expect(await (await POST(req("/api/decisions", "POST", one))).json()).toEqual({ ok: true, decisions_upserted: 1, ids: ["d1"] });
    expect(calls[0].values).toContain(JSON.stringify({ risk_usd: 25, rr: 2 }));
    const two = [{ symbol: "QQQ", action: "skip", rationale: "a" }, { symbol: "SPY", action: "trim", rationale: "b", technical_triggers: ["x"] }];
    expect((await (await POST(req("/api/decisions", "POST", { decisions: two }))).json()).decisions_upserted).toBe(2);
    expect((await (await POST(req("/api/decisions", "POST", two))).json()).decisions_upserted).toBe(2);
    calls.length = 0;
    expect((await POST(req("/api/decisions", "POST", [...two, { symbol: "SPY", action: "nope", rationale: "c" }]))).status).toBe(400);
    expect((await POST(req("/api/decisions", "POST", []))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it("GET returns decisions + counts and validates action", async () => {
    respond = (t) => t.includes("GROUP BY action") ? [{ action: "enter", n: 2 }, { action: "skip", n: 3 }]
      : t.includes("FROM trade_decisions") ? [{ id: "d1", timestamp: "2026-12-26T15:00:00Z", symbol: "SPY", action: "enter", technical_triggers: '["a"]', risk_math: "{}", rationale: "x" }] : [];
    const { GET } = await import("@/app/api/decisions/route");
    const j = await (await GET(req("/api/decisions?symbol=spy&action=enter&limit=10"))).json();
    expect(j.counts).toEqual({ all: 5, enter: 2, trim: 0, exit: 0, skip: 3 });
    expect(j.decisions[0]).toMatchObject({ id: "d1", technical_triggers: ["a"], risk_math: {} });
    const q = find(/ORDER BY timestamp DESC/)[0];
    expect(q.values).toContain("SPY"); expect(q.values).toContain("enter"); expect(q.values).toContain(10);
    expect((await GET(req("/api/decisions?action=buy"))).status).toBe(400);
  });
});

describe("thought_process on trades/positions + backward compatibility", () => {
  it("POST /api/portfolio stores thought_process (or reasoning) and decisions[]", async () => {
    const { POST } = await import("@/app/api/portfolio/route");
    const j = await (await POST(req("/api/portfolio", "POST", {
      trades: [{ id: "t1", symbol: "SPY", reasoning: { strategy: "ORB", technical_triggers: "VWAP" } }, { id: "t2", symbol: "QQQ" }],
      decisions: [{ id: "d9", symbol: "SPY", action: "enter", rationale: "ORB", trade_id: "t1" }],
    }))).json();
    expect(j).toMatchObject({ ok: true, trades_upserted: 2, decisions_upserted: 1, decision_ids: ["d9"] });
    const trades = find(/INSERT INTO portfolio_trades/);
    expect(trades[0].values).toContain(JSON.stringify({ strategy: "ORB", technical_triggers: ["VWAP"] }));
    expect(trades[1].values.at(-1)).toBeNull();
    expect(find(/INSERT INTO trade_decisions/)).toHaveLength(1);
    expect((await POST(req("/api/portfolio", "POST", { decisions: [{ symbol: "SPY", action: "bad", rationale: "x" }] }))).status).toBe(400);
    expect((await POST(req("/api/portfolio", "POST", { decisions: "x" }))).status).toBe(400);
  });

  it("legacy portfolio payloads keep their exact response shape", async () => {
    const { POST } = await import("@/app/api/portfolio/route");
    const j = await (await POST(req("/api/portfolio", "POST", { trade: { id: "a", symbol: "SPY" } }))).json();
    expect(j).toEqual({ ok: true, snapshot: false, snapshot_id: null, trades_upserted: 1, trade_ids: ["a"], strategies_upserted: 0 });
    expect((await POST(req("/api/portfolio", "POST", {}))).status).toBe(400);
  });

  it("GET /api/portfolio includes thought_process on trades and latest decisions", async () => {
    respond = (t) => t.includes("FROM portfolio_trades") ? [{ id: "t1", symbol: "SPY", qty: "1", pnl: null, thought_process: '{"strategy":"ORB","technical_triggers":"a"}' }, { id: "t2", symbol: "QQQ", thought_process: null }]
      : t.includes("FROM trade_decisions") && !t.includes("GROUP BY") ? [{ id: "d1", symbol: "SPY", action: "skip", rationale: "x", technical_triggers: [], risk_math: {} }] : [];
    const { GET } = await import("@/app/api/portfolio/route");
    const j = await (await GET(req("/api/portfolio"))).json();
    expect(j.synced).toBe(false);
    expect(j.trades[0].thought_process).toEqual({ strategy: "ORB", technical_triggers: ["a"] });
    expect(j.trades[1].thought_process).toBeNull();
    expect(j.decisions).toHaveLength(1);
    expect(find(/FROM trade_decisions/)[0].values).toContain(30);
    expect(j).toHaveProperty("real_vs_shadow");
  });

  it("POST /api/positions accepts thought_process and stays compatible without it", async () => {
    const { POST } = await import("@/app/api/positions/route");
    const base = { symbol: "SPY", side: "long", qty: 1, avg_entry: 600 };
    expect(await (await POST(req("/api/positions", "POST", { ...base, thought_process: { rationale: "ORB" } }))).json()).toEqual({ ok: true });
    expect(calls[0].text).toContain("thought_process");
    expect(calls[0].values).toContain(JSON.stringify({ rationale: "ORB" }));
    calls.length = 0;
    expect(await (await POST(req("/api/positions", "POST", base))).json()).toEqual({ ok: true });
    expect(calls[0].values.at(-1)).toBeNull();
  });
});
