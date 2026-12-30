import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { POST as postControl } from "@/app/api/control/route";
import { GET, POST } from "@/app/api/portfolio/route";
import * as positionsRoute from "@/app/api/positions/route";
import { sendApnsAlert } from "@/lib/apns";

// The Brokerage Manager pushes snapshots into Alena. Exercise both sides of
// that local storage boundary without credentials, a database or live quotes.
const db = vi.hoisted(() => vi.fn<(parts: TemplateStringsArray, ...args: unknown[]) => Promise<unknown[]>>());
vi.mock("@/lib/db", () => ({ sql: () => db }));
vi.mock("@/lib/migrate");
vi.mock("@/lib/apns", () => ({ sendApnsAlert: vi.fn(async () => null) }));
vi.mock("@/lib/http", async (original) => ({
  ...await original<typeof import("@/lib/http")>(),
  guardRead: () => null,
  readIngest: async (req: Request) => ({ body: await req.json() }),
  readAuthed: async (req: Request) => ({ body: await req.json() }),
}));

const url = "https://alena.invalid/api/portfolio";
const ingest = (body: unknown) => POST(new Request(url, { method: "POST", body: JSON.stringify(body) }));
const account = {
  account_mask: "demo", total_equity: "987.50", cash: "125.00", buying_power: "250.00",
  day_realized_pnl: "10.25", day_unrealized_pnl: "-22.75", daily_trades_count: 1,
  updated_at: "2026-03-09T15:00:00Z", open_positions_count: 2,
};
const positions = [
  { symbol: "SPY", qty: 2, avg_entry: 100, unrealized_pnl: "12.25" },
  { symbol: "QQQ", qty: 1, avg_entry: 80, live_pnl: "-5.50" },
];
const outbound = vi.fn<typeof fetch>();
const send = (path: string, method: string, body: unknown) => new Request("https://alena.invalid/api/" + path, { method, body: JSON.stringify(body) });
/** Tables a request wrote to, so a new side effect has to be reviewed here. */
const written = () => [...new Set(db.mock.calls.flatMap(([parts]) =>
  [...parts.join("?").matchAll(/\b(?:INSERT INTO|DELETE FROM|(?<!DO )UPDATE(?! SET)) +(\w+)/gi)].map((m) => m[1])))].sort();

describe("Robinhood snapshot boundary", () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(account.updated_at));
    db.mockReset().mockResolvedValue([]);
    outbound.mockReset().mockImplementation(async () => new Response(null, { status: 503 }));
    vi.stubGlobal("fetch", outbound);
    vi.mocked(sendApnsAlert).mockClear();
  });
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it.each(["place_order", "cancel_order", "modify_order", "buy", "sell"])("rejects %s as an ingest command", async (action) => {
    const response = await ingest({ action, symbol: "SPY", qty: 1, order_id: "sample" });
    expect(response.status).toBe(400);
    expect(db).not.toHaveBeenCalled();
    expect(outbound).not.toHaveBeenCalled();
  });

  it("records an account and a filled trade locally without sending any broker request", async () => {
    const response = await ingest({
      account, open_positions: positions,
      trade: { id: "filled", symbol: "SPY", side: "buy", qty: 2, entry_price: 100, outcome: "open" },
    });
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ snapshot: true, open_positions_upserted: 2, trade_ids: ["filled"] });
    const queries = db.mock.calls.map(([parts]) => parts.join("?"));
    expect(queries).toContainEqual(expect.stringMatching(/INSERT INTO portfolio_snapshots/i));
    expect(queries).toContainEqual(expect.stringMatching(/INSERT INTO portfolio_trades/i));
    expect(outbound).not.toHaveBeenCalled();
  });

  it("only reads quotes on refresh and separates daily, open and cumulative portfolio totals", async () => {
    db.mockImplementation(async (parts) => {
      const sql = parts.join("?");
      if (/FROM portfolio_snapshots/.test(sql)) return [{ ...account, meta: { open_positions: positions } }];
      if (/FROM portfolio_trades/.test(sql)) {
        // The latest page is a subset of the full trade history.
        if (/AS closed_trades_count/.test(sql)) return [{ closed_trades_count: 105, realized_pnl: "30.50", wins: 60, losses: 45 }];
        return [{ symbol: "SPY", closed_at: account.updated_at, pnl: "10.25", outcome: "win" }];
      }
      return [];
    });
    const response = await GET(new Request(url));
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({
      account: { total_equity: 987.5, cash: 125, buying_power: 250 },
      risk: { open_pnl: 6.75, daily_loss_cap: { cap_usd: 250, drawdown_usd: 12.5, used_pct: 5 } },
      grok_bot_pnl: { closed_trades_count: 105, realized_pnl: 30.5, unrealized_pnl: 6.75, total_pnl: 37.25 },
    });
    expect(written()).toEqual([]);
    const requests = outbound.mock.calls.map(([input, init]) => new Request(input, init));
    expect(requests.length).toBeGreaterThan(0);
    for (const request of requests) {
      expect(request.method).toBe("GET");
      expect(request.body).toBeNull();
      const target = new URL(request.url);
      expect(target.origin).toBe("https://query1.finance.yahoo.com");
      expect(target.pathname).toMatch(/^\/v8\/finance\/chart\/(SPY|QQQ)$/);
    }
  });

  it.each(["place_order", "cancel_order", "modify_order", "buy", "sell"])("rejects %s as a position command", async (action) => {
    for (const method of ["POST", "PATCH"] as const) {
      const response = await positionsRoute[method](send("positions", method, { action, symbol: "SPY", order_id: "sample" }));
      expect(response.status).toBe(400);
    }
    expect(db).not.toHaveBeenCalled();
    expect(outbound).not.toHaveBeenCalled();
  });

  it.each([
    ["POST", "open", 0], ["PATCH", "open", 0], ["POST", "closed", 0], ["POST", "stopped", 1], ["PATCH", "target_hit", 1],
  ] as const)("mirrors a position through %s as %s without telling any broker", async (method, status, notices) => {
    // The open row exists, so a stop or target really closes something.
    db.mockImplementation(async (parts) => (/UPDATE position_monitors SET/.test(parts.join("?")) ? [{ id: 1 }] : []));
    const response = await positionsRoute[method](send("positions", method, { symbol: "SPY", side: "long", qty: 2, avg_entry: 100, stop_price: 95, status }));
    expect(response.status).toBe(200);
    expect(written()).toEqual(["position_monitors", "ticker_history"]);
    expect(outbound).not.toHaveBeenCalled();
    expect(sendApnsAlert).toHaveBeenCalledTimes(notices);
  });

  it("lists mirrored positions without writing", async () => {
    db.mockResolvedValue([{ symbol: "SPY", side: "long", qty: 2, avg_entry: 100, status: "open", instrument_type: "equity" }]);
    const response = await positionsRoute.GET(new Request("https://alena.invalid/api/positions"));
    expect(response.status).toBe(200);
    expect((await response.json()).positions).toHaveLength(1);
    expect(written()).toEqual([]);
    for (const [input, init] of outbound.mock.calls) expect(new Request(input, init).method).toBe("GET");
  });

  it("asks for a new plan without passing on an instrument, side, size or order", async () => {
    vi.stubEnv("BROKERAGE_REROLL_WEBHOOK_URL", "https://planner.invalid/reroll");
    const response = await postControl(send("control", "POST", {
      date: "2026-03-09", reroll_plan: true, paused_new_entries: true, action: "place_order", order: { id: "x" }, symbol: "SPY", side: "buy", qty: 5,
    }));
    expect(response.status).toBe(200);
    expect(written()).toEqual(["daily_control"]);
    expect(outbound).toHaveBeenCalledTimes(1);
    const [target, init] = outbound.mock.calls[0];
    expect(target).toBe("https://planner.invalid/reroll");
    const body = JSON.parse(String(init?.body));
    expect(body.event_type).toBe("reroll_plan");
    expect(Object.keys(body).sort()).toEqual(["event_type", "note", "paused_new_entries", "reroll_acknowledged_at", "reroll_pending",
      "reroll_requested_at", "risk_preference", "trading_date", "updated_at", "updated_by"]);
  });

  it("stores a pause or risk preference without contacting anything", async () => {
    const response = await postControl(send("control", "POST", { date: "2026-03-09", paused_new_entries: true, risk_preference: "conservative" }));
    expect(response.status).toBe(200);
    expect(written()).toEqual(["daily_control"]);
    expect(outbound).not.toHaveBeenCalled();
  });
});
