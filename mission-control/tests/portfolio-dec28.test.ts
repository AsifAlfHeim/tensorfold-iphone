import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { computePreservationLadder, DAILY_LOSS_CAP_PCT } from "@/lib/preservationLadder";
import { computeRiskMeters } from "@/lib/portfolio";
import { preflight } from "@/lib/preflight";
import { GUARDRAILS, PLAYBOOK_SECTIONS } from "@/lib/playbookGuide";

const et = (h: number, m: number) => new Date(Date.UTC(2026, 11, 28, h + 5, m));
const acct = { account_mask: "x", total_equity: 245.04, cash: 211.04, buying_power: 211.04, day_realized_pnl: 0, day_unrealized_pnl: -8.5,
  open_positions_count: 1, daily_trades_count: 1, daily_trades_limit: 20, max_risk_per_trade_pct: 100, daily_loss_cap_pct: 25 };

describe("Dec 28 standing rules (Web)", () => {
  it("uses a strict 25% daily equity loss cap vs day-start equity", () => {
    expect(DAILY_LOSS_CAP_PCT).toBe(25);
    const k = computeRiskMeters(acct as never);
    expect(k.daily_loss_cap.pct).toBe(25);
    expect(k.daily_loss_cap.session_open_equity).toBe(253.54);
    expect(k.daily_loss_cap.cap_usd).toBe(63.39);
    expect(computeRiskMeters({ ...acct, daily_loss_cap_pct: 24 } as never).daily_loss_cap.pct).toBe(25);
  });
  it("has no per-trade cap and no daily trade-count cap", () => {
    const l = computePreservationLadder(acct)!;
    expect(l.guardrail.noDailyTradeCap).toBe(true);
    expect(l.guardrail.buyingPower).toBe(211.04);
    expect(l.guardrail.openPositions).toBe(1);
    const text = JSON.stringify([l.ladder.tiers, GUARDRAILS]);
    expect(text).not.toMatch(/24%|1–2 trades|max 25% of equity per trade|25% per trade/i);
    expect(text).toMatch(/no per-trade cap/i);
  });
  it("renders daily_trades_limit = 20 as a compact badge, never 20 pills", () => {
    const src = readFileSync(new URL("../components/RiskPreservationLadder.tsx", import.meta.url), "utf8");
    expect(src).toContain("No daily cap");
    expect(src).toContain("g.noDailyTradeCap");
    expect(src).not.toContain("{g.trades.count}/{g.trades.limit}"); // Round 10: no trade-count denominator
    expect(src).toMatch(/overflow: "hidden"/);
    expect(computePreservationLadder({ ...acct, daily_trades_limit: 2 })!.guardrail.noDailyTradeCap).toBe(false);
  });
  it("0DTE must be flat by 3:20 PM ET; non-0DTE swings may hold past close", () => {
    const zero = preflight({ max_loss: 40, dte: 0, bid: 1, ask: 1.02 }, acct, et(15, 25));
    expect(zero.checks.find((c) => c.id === "session")!.status).toBe("fail");
    const swing = preflight({ max_loss: 40, dte: 11, bid: 1, ask: 1.02 }, acct, et(15, 25));
    expect(swing.checks.find((c) => c.id === "session")!.status).toBe("pass");
    expect(swing.checks.find((c) => c.id === "session")!.reason).toMatch(/non-0DTE swing may hold past close/);
  });
  it("pre-flight sizing and buying power ignore the retired per-trade and trade-count caps", () => {
    const r = preflight({ max_loss: 150, dte: 11, bid: 1, ask: 1.02 }, { ...acct, daily_trades_count: 20 }, et(11, 0));
    const by = Object.fromEntries(r.checks.map((c) => [c.id, c.status]));
    expect(by.risk).toBe("pass"); // 150 > 25% of equity, but within $211.04 buying power
    expect(by.pdt).toBe("pass");
    expect(r.checks.find((c) => c.id === "pdt")!.reason).toMatch(/no daily cap/);
  });
  it("playbook guardrails describe the Dec 28 rules", () => {
    const all = JSON.stringify(PLAYBOOK_SECTIONS);
    expect(all).not.toMatch(/24% per Day|1–2 Trades per|Maximum of 1–2/);
    expect(GUARDRAILS.find((g) => g.id === "daily_loss_cap")!.badge).toBe("25% per Day");
    expect(GUARDRAILS.find((g) => g.id === "hard_flat_closeout")!.whatItMeasures).toMatch(/Non-0DTE swings may hold past close/);
  });
});

import { vi } from "vitest";
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray) => {
    const t = strings.join("?");
    if (/FROM market_snapshots/.test(t)) return Promise.resolve([{ symbol: "SPY", price: 737, quote_as_of: new Date().toISOString() }]);
    return Promise.resolve([]);
  },
}));

describe("underlying_quotes auto-fetch for open-position underlyings", () => {
  it("fetches a live Yahoo spot for SOXL when it is not in the watchlist snapshots", async () => {
    const { withUnderlyingQuotes } = await import("@/lib/underlyingPrice");
    const fetcher = vi.fn(async (u: string) => new Response(JSON.stringify({ chart: { result: [{ meta: { regularMarketPrice: 31.42, chartPreviousClose: 30, regularMarketTime: Math.floor(Date.now() / 1000) }, timestamp: [], indicators: { quote: [{}] } }] } }), { status: 200 })) as unknown as typeof fetch;
    const r = await withUnderlyingQuotes([{ symbol: "SOXL 2027-01-08 44/46 CALL DEBIT SPREAD", underlying: "SOXL", instrument_type: "multi_leg_option", status: "open" }], { fetcher });
    expect(r.underlying_quotes.SOXL).toMatchObject({ symbol: "SOXL", price: 31.42, source: "yahoo", live: true });
    expect(r.positions[0]).toMatchObject({ underlying_price: 31.42, underlying_price_source: "yahoo" });
    expect((fetcher as unknown as { mock: { calls: unknown[][] } }).mock.calls.some((c) => String(c[0]).includes("SOXL"))).toBe(true);
  });
  it("uses a fresh snapshot for watchlist underlyings without calling Yahoo", async () => {
    const { underlyingQuotes } = await import("@/lib/underlyingPrice");
    const fetcher = vi.fn() as unknown as typeof fetch;
    const q = await underlyingQuotes([{ symbol: "SPY", underlying: "SPY", instrument_type: "option" }], { fetcher });
    expect(q.SPY).toMatchObject({ price: 737, source: "snapshot" });
    expect(fetcher).not.toHaveBeenCalled();
  });
});
