import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { robinhoodSyncPillar, toAccount } from "@/lib/aiFleet";
import { computeRiskMeters, dailyFiguresAreCurrent, type Account } from "@/lib/portfolio";

const et = (s: string) => new Date(`${s}-05:00`);

const baseAcct = (updatedAt: string, over: Partial<Account> = {}): Account => ({
  account_mask: "0642",
  total_equity: 850,
  cash: 850,
  buying_power: 850,
  day_realized_pnl: -50,
  day_unrealized_pnl: -10,
  open_positions_count: 1,
  daily_trades_count: 2,
  daily_trades_limit: 20,
  max_risk_per_trade_pct: 100,
  daily_loss_cap_pct: 25,
  updated_at: et(updatedAt).toISOString(),
  ...over,
});

describe("Batch 1: Stale risk/P&L and Robinhood sync health", () => {
  it("marks intraday risk stale past 30m across the entire regular session including 3:20-4:00 PM flatten window", () => {
    // 3:19 PM with 35m-old sync
    expect(computeRiskMeters(baseAcct("2026-12-30T14:44:00"), et("2026-12-30T15:19:00"))).toMatchObject({ available: false, stale: true });
    // 3:21 PM with 35m-old sync (flatten window)
    expect(computeRiskMeters(baseAcct("2026-12-30T14:46:00"), et("2026-12-30T15:21:00"))).toMatchObject({ available: false, stale: true });
    // 3:45 PM with 200m-old sync (Claude M1)
    expect(computeRiskMeters(baseAcct("2026-12-30T12:25:00"), et("2026-12-30T15:45:00"))).toMatchObject({ available: false, stale: true });
    // 3:59 PM with 35m-old sync
    expect(computeRiskMeters(baseAcct("2026-12-30T15:24:00"), et("2026-12-30T15:59:00"))).toMatchObject({ available: false, stale: true });
    // 2:55 PM with 9:31 AM sync (Opus M3)
    expect(computeRiskMeters(baseAcct("2026-12-30T09:31:00"), et("2026-12-30T14:55:00"))).toMatchObject({ available: false, stale: true });
    // Half-day (Dec 24) 12:30 PM with 11:30 AM sync (60m old, inside 12:20-13:00 flatten window)
    expect(computeRiskMeters(baseAcct("2026-12-24T11:30:00"), et("2026-12-24T12:30:00"))).toMatchObject({ available: false, stale: true });
    // Same-session 24m-old sync remains fresh (matches existing adm354-daily-reset behavior)
    expect(computeRiskMeters(baseAcct("2026-12-28T15:16:00"), et("2026-12-28T15:40:00"))).toMatchObject({ available: true, stale: false });
  });

  it("flags sync that died mid-morning as unhealthy after market close, while keeping near-close syncs green", () => {
    // Died at 10:15 AM -> red at 4:30 PM and 7:00 PM (Claude M3)
    const p430 = robinhoodSyncPillar(et("2026-12-30T10:15:00"), et("2026-12-30T16:30:00"));
    expect(p430.level).toBe("red");
    expect(p430.detail).toMatch(/Sync stopped .*before close/i);
    expect(p430.jump_target).not.toBeNull();
    expect(robinhoodSyncPillar(et("2026-12-30T10:15:00"), et("2026-12-30T19:00:00")).level).toBe("red");
    expect(computeRiskMeters(baseAcct("2026-12-30T10:15:00"), et("2026-12-30T16:30:00"))).toMatchObject({ available: false, stale: true });

    // Stopped 90m before close (2:30 PM) -> amber after close
    expect(robinhoodSyncPillar(et("2026-12-30T14:30:00"), et("2026-12-30T16:30:00")).level).toBe("amber");

    // Near-close sync (3:16 PM on full day, 12:15 PM on half-day) -> green after close
    expect(robinhoodSyncPillar(et("2026-12-28T15:16:00"), et("2026-12-28T18:00:00")).level).toBe("green");
    expect(robinhoodSyncPillar(et("2026-12-24T12:15:00"), et("2026-12-24T13:30:00")).level).toBe("green");
    expect(computeRiskMeters(baseAcct("2026-12-28T15:16:00"), et("2026-12-28T18:00:00"))).toMatchObject({ available: true, stale: false });
  });

  it("treats invalid updated_at strings as not current and tolerates invalid dates in aiFleet toAccount", () => {
    expect(dailyFiguresAreCurrent("not-a-date", et("2026-12-30T11:00:00"))).toBe(false);
    const acc = toAccount({ account_id: "x", resets_at: "not-a-date", last_synced_at: "bad" });
    expect(acc.resets_at).toBeNull();
    expect(acc.last_synced_at).toBe(new Date(0).toISOString());
  });

  it("DashboardShell uses isRegularHours + ROBINHOOD_STALE_MINUTES and PortfolioRiskSummary gates on available/stale", () => {
    const shell = readFileSync(new URL("../components/DashboardShell.tsx", import.meta.url), "utf8");
    expect(shell).toContain("isRegularHours(now)");
    expect(shell).toContain("ROBINHOOD_STALE_MINUTES*60000");
    expect(shell).not.toContain('session?.phase==="counting"');

    const summary = readFileSync(new URL("../components/PortfolioRiskSummary.tsx", import.meta.url), "utf8");
    expect(summary).toContain("initialRisk.available === false");
    expect(summary).toContain("initialRisk.stale === true");
  });
});
