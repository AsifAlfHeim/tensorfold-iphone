import { beforeEach, describe, expect, it, vi } from "vitest";
import { makeSession } from "@/lib/auth";

// Tagged-template recorder; `next` lets a test queue per-call results. No real DB.
const calls: { text: string; values: unknown[] }[] = [];
let rows: unknown[] = [];
let queue: unknown[][] = [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    calls.push({ text: strings.join("?"), values });
    if (strings[0].includes("INSERT INTO market_snapshots")) return Promise.resolve([{ symbol: values[0] }]);
    return Promise.resolve(queue.length ? queue.shift() : rows);
  },
}));
vi.mock("@/lib/apns", async (orig) => ({
  ...(await orig<typeof import("@/lib/apns")>()),
  sendApnsAlert: vi.fn(async () => ({ configured: false, sent: 0, failed: 0, devices: 0, pruned: 0 })),
}));

const KEY = "ingest-key";
const URL0 = "https://alena.example.com/api/x";
const req = (method: string, body?: unknown, { auth = `Bearer ${KEY}`, url = URL0, cookie = "" } = {}) =>
  new Request(url, {
    method, headers: { ...(auth ? { authorization: auth } : {}), ...(cookie ? { cookie } : {}), "content-type": "application/json" },
    body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
const textOf = (re: RegExp) => calls.find((c) => re.test(c.text));
/** Option POSTs look up open rows for the same contract before writing. */
const upsert = () => textOf(/INSERT INTO position_monitors/)!;

beforeEach(() => {
  calls.length = 0; rows = []; queue = [];
  process.env.INGEST_API_KEY = KEY;
  process.env.SESSION_SECRET = "s3cret";
  delete process.env.INGEST_HMAC_SECRET;
});

describe("watchlist helpers", () => {
  it("normalizes tickers and orders core first", async () => {
    const w = await import("@/lib/watchlist");
    expect(w.normalizeTicker(" nvda ")).toBe("NVDA");
    expect(w.normalizeTicker("brk.b")).toBe("BRK.B");
    expect(w.normalizeTicker("1ABC")).toBeNull();
    expect(w.normalizeTicker("TOOLONGTICK")).toBeNull();
    expect(w.normalizeTicker("NV DA")).toBeNull();
    expect(w.watchlistSymbols([{ symbol: "TSLA" }, { symbol: "AAPL" }, { symbol: "VIX" }])).toEqual(["SPY", "QQQ", "VIX", "AAPL", "TSLA"]);
    expect(w.isCoreSymbol("vix")).toBe(true);
  });
});

describe("/api/watchlist CRUD", () => {
  it("GET requires auth, ensures core symbols, and orders SPY/QQQ/VIX first", async () => {
    const { GET } = await import("@/app/api/watchlist/route");
    expect((await GET(req("GET", undefined, { auth: "" }))).status).toBe(401);
    rows = [{ symbol: "NVDA", core: false, added_by: "user", notes: null, added_at: "2026-12-26" },
      { symbol: "QQQ", core: true, added_by: "system", notes: null, added_at: "2026-12-26" }];
    const j = await (await GET(req("GET"))).json();
    expect(j.symbols).toEqual(["SPY", "QQQ", "VIX", "NVDA"]);
    expect(j.core_symbols).toEqual(["SPY", "QQQ", "VIX"]);
    expect(j.items.map((i: { symbol: string }) => i.symbol)).toEqual(["SPY", "QQQ", "VIX", "NVDA"]);
    expect(j.items[0].core).toBe(true);
    expect(textOf(/INSERT INTO watchlist_symbols/)!.text).toContain("ON CONFLICT (symbol) DO UPDATE SET core = TRUE");
  });

  it("POST adds a ticker via Bearer and via dashboard session cookie", async () => {
    const { POST } = await import("@/app/api/watchlist/route");
    queue = [[{ symbol: "NVDA", core: false, added_by: "ios", notes: "AI", added_at: "t" }], [], [{ symbol: "NVDA", core: false }]];
    const j = await (await POST(req("POST", { symbol: " nvda ", notes: "AI", added_by: "ios" }))).json();
    expect(j).toMatchObject({ ok: true, symbol: "NVDA", item: { symbol: "NVDA", notes: "AI" }, symbols: ["SPY", "QQQ", "VIX", "NVDA"] });
    const ins = textOf(/INSERT INTO watchlist_symbols \(symbol, core, added_by, notes\)/)!;
    expect(ins.values).toEqual(["NVDA", false, "ios", "AI"]);
    calls.length = 0;
    const cookie = `mc_session=${makeSession()}`;
    const res = await POST(req("POST", { symbol: "AMD" }, { auth: "", cookie }));
    expect(res.status).toBe(200);
    expect(textOf(/INSERT INTO watchlist_symbols \(symbol, core, added_by, notes\)/)!.values).toEqual(["AMD", false, "user", null]);
  });

  it("POST rejects invalid tickers, bad JSON and unauthenticated callers without writing", async () => {
    const { POST } = await import("@/app/api/watchlist/route");
    expect((await POST(req("POST", { symbol: "1BAD" }))).status).toBe(400);
    expect((await POST(req("POST", { symbol: "DROP TABLE" }))).status).toBe(400);
    expect((await POST(req("POST", "{nope"))).status).toBe(400);
    expect((await POST(req("POST", { symbol: "NVDA" }, { auth: "Bearer wrong" }))).status).toBe(401);
    expect(calls).toHaveLength(0);
  });

  it("DELETE refuses core symbols", async () => {
    const { DELETE } = await import("@/app/api/watchlist/route");
    for (const s of ["SPY", "qqq", "VIX"]) {
      const res = await DELETE(req("DELETE", undefined, { url: `${URL0}?symbol=${s}` }));
      expect(res.status).toBe(400);
      expect(await res.json()).toEqual({ error: "Cannot remove core symbol" });
    }
    expect((await DELETE(req("DELETE", { symbol: "VIX" }))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it("DELETE removes a custom ticker (query or body) from watchlist and market_snapshots", async () => {
    const { DELETE } = await import("@/app/api/watchlist/route");
    const j = await (await DELETE(req("DELETE", undefined, { url: `${URL0}?symbol=nvda` }))).json();
    expect(j).toEqual({ ok: true, removed: "NVDA", symbols: ["SPY", "QQQ", "VIX"] });
    expect(textOf(/DELETE FROM watchlist_symbols/)!.values).toEqual(["NVDA"]);
    const snap = textOf(/DELETE FROM market_snapshots/)!;
    expect(snap.values[0]).toBe("NVDA");
    expect(snap.values[1]).toEqual(["SPY", "QQQ", "VIX"]);
    calls.length = 0;
    expect((await (await DELETE(req("DELETE", { symbol: "amd" }))).json()).removed).toBe("AMD");
    expect((await DELETE(req("DELETE", {}))).status).toBe(400);
  });
});

describe("/api/market rich indicators", () => {
  const rich = { symbol: "nvda", price: 150.25, day_change: -2.5, day_change_pct: -1.64, day_high: 153, day_low: 149.1,
    volume: 123456789.4, rsi_14: 41.2, macd: { line: -0.8, signal: -0.5, histogram: -0.3 }, trend_strength: 27.5,
    key_levels: { support: [148, "146.5", "x"], resistance: [155] } };

  it("upserts every new field with JSONB serialization", async () => {
    const { POST } = await import("@/app/api/market/route");
    const j = await (await POST(req("POST", rich))).json();
    expect(j).toEqual({ ok: true, upserted: 1 });
    const v = calls[0].values;
    expect(v.slice(0, 2)).toEqual(["NVDA", 150.25]);
    expect(v.slice(10, 19)).toEqual([-2.5, -1.64, 153, 149.1, 123456789, 41.2,
      JSON.stringify({ line: -0.8, signal: -0.5, histogram: -0.3 }), 27.5, JSON.stringify({ support: [148, 146.5], resistance: [155] })]);
    expect(calls[0].text).toContain("key_levels = COALESCE(EXCLUDED.key_levels, market_snapshots.key_levels)");
  });

  it("stays backward compatible with legacy payloads (new fields null)", async () => {
    const { POST } = await import("@/app/api/market/route");
    const j = await (await POST(req("POST", { symbol: "SPY", price: 600, vwap: 599, regime: "trend_up" }))).json();
    expect(j).toEqual({ ok: true, upserted: 1 });
    expect(calls[0].values.slice(10, 19)).toEqual([null, null, null, null, null, null, null, null, null]);
  });

  it("rejects malformed rich fields before writing", async () => {
    const { POST } = await import("@/app/api/market/route");
    for (const bad of [{ rsi_14: 140 }, { rsi_14: "x" }, { trend_strength: -1 }, { macd: { line: 1 } }, { key_levels: [1, 2] }, { volume: "lots" }])
      expect((await POST(req("POST", { symbol: "SPY", price: 1, ...bad }))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it("GET returns snapshots, missing_core and ordered watchlist", async () => {
    const { GET } = await import("@/app/api/market/route");
    queue = [[{ symbol: "NVDA", price: "1" }, { symbol: "QQQ", price: "2" }], [], [{ symbol: "NVDA" }, { symbol: "AMD" }]];
    const j = await (await GET(req("GET"))).json();
    expect(j.snapshots.map((s: { symbol: string }) => s.symbol)).toEqual(["QQQ", "NVDA"]);
    expect(j.missing_core).toEqual(["SPY"]);
    expect(j.watchlist).toEqual(["SPY", "QQQ", "VIX", "AMD", "NVDA"]);
  });
});

describe("migrations", () => {
  it("are idempotent and cover all new columns/tables", async () => {
    const m = await import("@/lib/migrate");
    const all = [...m.MARKET_DDL, ...m.WATCHLIST_DDL, ...m.POSITIONS_DDL].join("\n");
    for (const c of ["day_change", "day_change_pct", "day_high", "day_low", "volume", "rsi_14", "macd", "trend_strength", "key_levels",
      "instrument_type", "underlying", "strategy_name", "legs", "net_debit_credit", "net_type", "live_pnl", "dte"])
      expect(all).toMatch(new RegExp(`ADD COLUMN IF NOT EXISTS ${c} `));
    expect(all).toContain("CREATE TABLE IF NOT EXISTS watchlist_symbols");
    expect([...m.MARKET_DDL, ...m.POSITIONS_DDL].every((s) => s.includes("IF NOT EXISTS"))).toBe(true);
    const fs = await import("node:fs");
    const schema = fs.readFileSync(new URL("../db/schema.sql", import.meta.url), "utf8");
    for (const s of [...m.MARKET_DDL, ...m.POSITIONS_DDL]) expect(schema).toContain(s);
  });
});

const IRON_CONDOR = {
  underlying: "spy", strategy_name: "Iron Condor", net_type: "credit", net_debit_credit: 1.35, qty: 2,
  profit_target: 0.65, stop_loss: 2.7, unrealized_pnl: 42.5,
  legs: [
    { strike: 590, expiry: "2027-01-15", option_type: "put", side: "buy", qty: 2, entry_price: 0.9, mark_price: 0.7 },
    { strike: 595, expiry: "2027-01-15", option_type: "put", side: "sell", qty: 2, entry_price: 1.6, mark_price: 1.2 },
    { strike: 615, expiry: "2027-01-15", option_type: "call", side: "sell", qty: 2, entry_price: 1.4, mark_price: 1.0 },
    { strike: 620, expiry: "2027-01-15", option_type: "call", side: "buy", qty: 2, entry_price: 0.75, mark_price: 0.5 },
  ],
};

describe("options lib", () => {
  it("parses legs, infers instrument type, computes DTE", async () => {
    const o = await import("@/lib/options");
    const now = new Date("2026-12-26T15:00:00Z");
    const f = o.parseOptionFields(IRON_CONDOR, now) as import("@/lib/options").OptionFields;
    expect(f.instrument_type).toBe("multi_leg_option");
    expect(f.underlying).toBe("SPY");
    expect(f.dte).toBe(20);
    expect(f.live_pnl).toBe(42.5);
    expect(o.deriveSymbol(f)).toBe("SPY IRON CONDOR");
    const single = o.parseOptionFields({ legs: [{ option_symbol: "nvda270115c00150000", strike: 150, expiry: "2027-01-15", option_type: "C", side: "long" }] }, now) as import("@/lib/options").OptionFields;
    expect(single.instrument_type).toBe("option");
    expect(single.underlying).toBe("NVDA");
    expect(single.legs[0]).toMatchObject({ option_type: "call", side: "buy", qty: 1, entry_price: null });
    expect((o.parseOptionFields({ symbol: "AAPL" }) as import("@/lib/options").OptionFields).instrument_type).toBe("equity");
    expect(o.parseOptionFields({ legs: [{ strike: 1, expiry: "nope", option_type: "call", side: "buy" }] })).toMatch(/expiry/);
    expect(o.parseOptionFields({ legs: [{ strike: 1, expiry: "2027-01-01", option_type: "straddle", side: "buy" }] })).toMatch(/option_type/);
    expect(o.parseOptionFields({ legs: "x" })).toMatch(/array/);
    expect(o.parseOptionFields({ instrument_type: "future" })).toMatch(/instrument_type/);
    expect(o.legLabel(f.legs[1])).toBe("SELL 2 595P 2027-01-15 @ 1.60 → 1.20");
  });

  it("merges and de-duplicates active option strategies from both sources", async () => {
    const o = await import("@/lib/options");
    const monitor = { symbol: "SPY IRON CONDOR", strategy_name: "Iron Condor", instrument_type: "multi_leg_option", legs: JSON.stringify(IRON_CONDOR.legs), status: "open", qty: "2.000000", net_debit_credit: "1.3500" };
    const equity = { symbol: "AAPL", instrument_type: "equity", legs: [], status: "open" };
    const bm = o.normalizeOpenPosition(IRON_CONDOR, 0) as Record<string, unknown>;
    const other = o.normalizeOpenPosition({ symbol: "QQQ", legs: [{ strike: 500, expiry: "2027-01-15", option_type: "call", side: "buy" }] }, 1) as Record<string, unknown>;
    const all = o.activeOptionStrategies([monitor, equity], [bm, other]);
    expect(all.map((p) => p.symbol)).toEqual(["SPY IRON CONDOR", "QQQ"]);
    expect(all[0]).toMatchObject({ source: "monitor", qty: 2, net_debit_credit: 1.35 });
    expect((all[0].legs as unknown[]).length).toBe(4);
    expect(o.underlyingOf(all[1])).toBe("QQQ");
  });
});

describe("/api/positions options", () => {
  it("stores a multi-leg credit strategy with derived symbol, side, avg_entry, aliases and DTE", async () => {
    const { POST } = await import("@/app/api/positions/route");
    const res = await POST(req("POST", IRON_CONDOR));
    expect(await res.json()).toEqual({ ok: true });
    const v = upsert().values;
    expect(v.slice(0, 7)).toEqual(["SPY IRON CONDOR", "short", 2, 1.35, 0.65, 2.7, null]);
    expect(v[7]).toBe("multi_leg_option");
    expect(v[8]).toBe("SPY");
    expect(v[9]).toBe("Iron Condor");
    expect(JSON.parse(v[10] as string)).toHaveLength(4);
    expect(v.slice(11, 14)).toEqual([1.35, "credit", 42.5]);
    expect(Number.isInteger(v[14])).toBe(true);
    expect(upsert().text).toContain("legs = EXCLUDED.legs");
  });

  it("stores a single long option with explicit dte and debit default side", async () => {
    const { POST } = await import("@/app/api/positions/route");
    await POST(req("POST", { underlying: "NVDA", net_price: -3.2, dte: 7, live_pnl: -15,
      legs: [{ option_symbol: "NVDA270115C00150000", strike: 150, expiry: "2027-01-15", option_type: "call", side: "buy", qty: 1, entry_price: 3.2, mark_price: 3.05 }] }));
    const v = upsert().values;
    expect(v.slice(0, 4)).toEqual(["NVDA270115C00150000", "long", 1, 3.2]);
    expect(v[7]).toBe("option");
    expect(v[14]).toBe(7);
  });

  it("keeps legacy equity payloads unchanged and rejects bad option payloads", async () => {
    const { POST } = await import("@/app/api/positions/route");
    await POST(req("POST", { symbol: "tsla", side: "long", qty: 5, avg_entry: 250, target: 270, stop: 240 }));
    const v = calls[0].values;
    expect(v.slice(0, 7)).toEqual(["TSLA", "long", 5, 250, 270, 240, null]);
    expect(v.slice(7, 15)).toEqual(["equity", null, null, "[]", null, null, null, null]);
    calls.length = 0;
    expect((await POST(req("POST", { symbol: "TSLA", side: "long", qty: 1 }))).status).toBe(400);
    expect((await POST(req("POST", { legs: [{ strike: -1, expiry: "2027-01-01", option_type: "call", side: "buy" }] }))).status).toBe(400);
    expect((await POST(req("POST", { ...IRON_CONDOR, net_type: "both" }))).status).toBe(400);
    expect((await POST(req("POST", { ...IRON_CONDOR, dte: 1.5 }))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it("keeps a second strike in its own row and reuses the row for the same contract", async () => {
    const { POST } = await import("@/app/api/positions/route");
    const put = (strike: number) => ({ underlying: "SPY", strategy_name: "Long Put", net_price: 1, legs: [{ strike, expiry: "2027-01-15", option_type: "put", side: "buy", qty: 1 }] });
    const open = [{ symbol: "SPY LONG PUT", underlying: "SPY", legs: put(590).legs }];
    queue = [open];
    await POST(req("POST", put(580)));
    expect(upsert().values[0]).toBe("SPY LONG PUT · 580P 2027-01-15");
    calls.length = 0; queue = [open];
    await POST(req("POST", put(590)));
    expect(upsert().values[0]).toBe("SPY LONG PUT");
  });

  it("GET returns parsed legs and numeric fields", async () => {
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-12-28T15:00:00Z") });
    const { GET } = await import("@/app/api/positions/route");
    rows = [{ id: 1, symbol: "SPY IRON CONDOR", side: "short", qty: "2.000000", avg_entry: "1.3500", legs: JSON.stringify(IRON_CONDOR.legs),
      instrument_type: "multi_leg_option", net_debit_credit: "1.3500", live_pnl: "42.5000", dte: 20, status: "open" },
      { id: 2, symbol: "AAPL", side: "long", qty: "1", avg_entry: "200", legs: [], instrument_type: "equity", status: "open" }];
    const j = await (await GET(req("GET"))).json();
    expect(j.positions[0]).toMatchObject({ qty: 2, avg_entry: 1.35, net_debit_credit: 1.35, live_pnl: 42.5, dte: 18, instrument_type: "multi_leg_option" });
    expect(j.positions[0].legs[1]).toMatchObject({ strike: 595, side: "sell", option_type: "put" });
    expect(j.positions[1]).toMatchObject({ symbol: "AAPL", instrument_type: "equity", legs: [], avg_entry: 200 });
    vi.useRealTimers();
  });
});

describe("/api/portfolio open_positions", () => {
  const account = { account_mask: "****1234", total_equity: 800, cash: 300, buying_power: 600 };

  it("normalizes option, multi-leg and equity open_positions into snapshot meta", async () => {
    const { POST } = await import("@/app/api/portfolio/route");
    rows = [{ id: 9 }];
    const res = await POST(req("POST", { account: { ...account, open_positions: [
      IRON_CONDOR,
      { symbol: "QQQ270115P00480000", legs: [{ strike: 480, expiry: "2027-01-15", option_type: "put", side: "buy", qty: 1, entry_price: 2.1 }], net_debit_credit: -2.1, target_price: 4, stop_price: 1 },
      { symbol: "aapl", qty: 3, avg_entry: 200, broker_note: "keep me" },
    ] } }));
    const j = await res.json();
    expect(j).toMatchObject({ ok: true, snapshot: true, open_positions_upserted: 3 });
    const meta = JSON.parse(calls.find((c) => /portfolio_snapshots/.test(c.text))!.values[11] as string);
    const [ic, put, eq] = meta.open_positions;
    expect(ic).toMatchObject({ symbol: "SPY IRON CONDOR", instrument_type: "multi_leg_option", underlying: "SPY", strategy_name: "Iron Condor",
      net_type: "credit", net_debit_credit: 1.35, qty: 2, target_price: 0.65, profit_target: 0.65, stop_loss: 2.7, stop_price: 2.7,
      live_pnl: 42.5, unrealized_pnl: 42.5 });
    expect(ic.legs).toHaveLength(4);
    expect(typeof ic.dte).toBe("number");
    expect(put).toMatchObject({ instrument_type: "option", underlying: "QQQ", target_price: 4, stop_loss: 1 });
    expect(eq).toMatchObject({ symbol: "AAPL", instrument_type: "equity", legs: [], qty: 3, broker_note: "keep me", avg_entry: 200 });
  });

  it("accepts top-level open_positions alongside top-level account fields", async () => {
    const { POST } = await import("@/app/api/portfolio/route");
    rows = [{ id: 1 }];
    const j = await (await POST(req("POST", { ...account, open_positions: [IRON_CONDOR] }))).json();
    expect(j.open_positions_upserted).toBe(1);
  });

  it("rejects malformed open_positions before writing and stays compatible without them", async () => {
    const { POST } = await import("@/app/api/portfolio/route");
    expect((await POST(req("POST", { account: { ...account, open_positions: "x" } }))).status).toBe(400);
    expect((await POST(req("POST", { account: { ...account, open_positions: [{ legs: [{ strike: 1 }] }] } }))).status).toBe(400);
    expect((await POST(req("POST", { open_positions: [IRON_CONDOR] }))).status).toBe(400);
    expect(calls).toHaveLength(0);
    rows = [{ id: 2 }];
    const j = await (await POST(req("POST", { account }))).json();
    expect(j).toEqual({ ok: true, snapshot: true, snapshot_id: 2, trades_upserted: 0, trade_ids: [], strategies_upserted: 0 });
  });

  it("GET surfaces normalized open_positions from the latest snapshot", async () => {
    const { loadPortfolio } = await import("@/lib/portfolioData");
    queue = [[{ ...account, id: 1, updated_at: "2026-12-26T20:00:00Z", meta: { open_positions: [IRON_CONDOR, { symbol: "AAPL", qty: 1 }] } }], [], [], [], [], []];
    const pf = await loadPortfolio();
    expect(pf.open_positions.map((p: Record<string, unknown>) => p.instrument_type)).toEqual(["multi_leg_option", "equity"]);
    queue = [[], [], [], [], [], []];
    expect((await loadPortfolio()).open_positions).toEqual([]);
  });
});
