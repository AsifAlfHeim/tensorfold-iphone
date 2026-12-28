import { describe, expect, it } from "vitest";
import { computeGrokBotPnL, isClosedTrade } from "@/lib/portfolio";
import { ACTIVE_STRATEGIES, GUARDRAILS, PLAYBOOK_SECTIONS, playbookEntry } from "@/lib/playbookGuide";
import { topics } from "../components/playbookData";

const trades = [
  { pnl: 12.5, outcome: "win", exit_price: 1.2, closed_at: null },
  { pnl: -8, outcome: "loss", exit_price: null, closed_at: null },
  { pnl: 0, outcome: "breakeven", exit_price: null, closed_at: null },
  { pnl: 5, outcome: null, exit_price: null, closed_at: "2026-12-28T15:00:00Z" },
  { pnl: 4, outcome: null, exit_price: 2.1, closed_at: null },
  { pnl: 30, outcome: "open", exit_price: 1, closed_at: "2026-12-28T15:00:00Z" },
  { pnl: 9, outcome: null, exit_price: null, closed_at: null },
  { pnl: null, outcome: "win", exit_price: 1, closed_at: null },
];

describe("computeGrokBotPnL", () => {
  it("counts closed trades without closed_at and never double-counts open rows", () => {
    expect(trades.map(isClosedTrade)).toEqual([true, true, true, true, true, false, false, false]);
    const r = computeGrokBotPnL({ trades, open_positions: [{ unrealized_pnl: 3.25 }, { live_pnl: -1 }] });
    expect(r).toEqual({ total_pnl: 15.75, realized_pnl: 13.5, unrealized_pnl: 2.25, closed_trades_count: 5,
      open_positions_count: 2, wins: 3, losses: 1, win_rate_pct: 60, excludes_deposits: true });
  });
  it("prefers the SQL aggregate and falls back to account unrealized when no positions", () => {
    const r = computeGrokBotPnL({ aggregate: { closed_trades_count: 6, realized_pnl: -20.4, wins: 2, losses: 4 }, trades,
      open_positions: [], account: { open_positions_count: 2, day_unrealized_pnl: 7.1 } });
    expect(r.realized_pnl).toBe(-20.4);
    expect(r.unrealized_pnl).toBe(7.1);
    expect(r.total_pnl).toBe(-13.3);
    expect(r.open_positions_count).toBe(2);
    expect(r.win_rate_pct).toBe(33.33);
  });
  it("excludes deposits/cashflows and returns null win rate with no closed trades", () => {
    const r = computeGrokBotPnL({ trades: [], open_positions: [], account: { open_positions_count: 0, day_unrealized_pnl: 99 },
      ...({ cashflows: [{ amount: 500, kind: "deposit" }] } as object) });
    expect(r.total_pnl).toBe(0);
    expect(r.win_rate_pct).toBeNull();
    expect(r.excludes_deposits).toBe(true);
  });
});

describe("4-Tier Hybrid Playbook copy", () => {
  const all = JSON.stringify(PLAYBOOK_SECTIONS);
  it("lists the four tiers", () => {
    expect(ACTIVE_STRATEGIES.map((x) => x.title.split(":")[0])).toEqual(["Tier 1 (Core)", "Tier 2 (0DTE Sprint)", "Tier 3 (ETF OCO)", "Tier 4 (Selective Crypto)"]);
    expect(all).toMatch(/1–4 DTE/); expect(all).toMatch(/50–65%/); expect(all).toMatch(/3:00–3:20 PM ET only once the spread is 0DTE/);
    expect(all).toMatch(/\$75–\$95/); expect(all).toMatch(/-30% stop-loss/); expect(all).toMatch(/\+50% and again at \+100%/);
    expect(all).toMatch(/at most \$95/); expect(all).toMatch(/GTC only/);
  });
  it("has the guardrails and no legacy caps", () => {
    expect(GUARDRAILS.map((g) => g.id)).toEqual(expect.arrayContaining(["bp_reserve", "consecutive_loss_pause", "daily_loss_cap", "hard_flat_closeout"]));
    expect(all).toMatch(/~\$50/); expect(all).toMatch(/2 consecutive losing trades/); expect(all).toMatch(/25% daily equity loss cap/);
    expect(all).not.toMatch(/24%|max 2 trades/i);
  });
  it("keeps popover ids resolving", () => {
    for (const id of ["vwap", "orb", "ema_9_20", "rsi_14", "daily_loss_cap", "hard_flat_closeout"]) expect(playbookEntry(id), id).not.toBeNull();
    const ids = new Set(topics.map((t) => t.id));
    for (const id of ["credit", "momentum", "oco", "debit", "crypto", "reserve", "pause", "daily", "flat"]) expect(ids.has(id), id).toBe(true);
  });
});
