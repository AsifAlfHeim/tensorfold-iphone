import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { GET, POST } from "@/app/api/portfolio/route";

// The Brokerage Manager pushes snapshots into Alena. Exercise both sides of
// that local storage boundary without credentials, a database or live quotes.
const db = vi.hoisted(() => vi.fn<(parts: TemplateStringsArray, ...args: unknown[]) => Promise<unknown[]>>());
vi.mock("@/lib/db", () => ({ sql: () => db }));
vi.mock("@/lib/migrate");
vi.mock("@/lib/http", async (original) => ({
  ...await original<typeof import("@/lib/http")>(),
  guardRead: () => null,
  readIngest: async (req: Request) => ({ body: await req.json() }),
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

describe("Robinhood snapshot boundary", () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(account.updated_at));
    db.mockReset().mockResolvedValue([]);
    outbound.mockReset().mockImplementation(async () => new Response(null, { status: 503 }));
    vi.stubGlobal("fetch", outbound);
  });
  afterEach(() => {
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
});
