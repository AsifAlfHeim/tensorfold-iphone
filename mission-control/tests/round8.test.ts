import { describe, expect, it } from "vitest";
import { AI_FLEET_DDL } from "@/lib/migrate";
import {
  ACCOUNT_STALE_MINUTES, SYNC_COOLDOWN_SECONDS, buildSevenDaySparkline, computeAlertTriggers, computeBestAvailableLane,
  computeEffectiveStatus, computeSpendSummary, computeSyncCooldownRemaining, computeSystemHealth, defaultReauthSupport,
  formatRelativeSync, formatResetCountdown, type AiFleetAccount,
} from "@/lib/aiFleet";

const NOW = new Date("2026-12-28T15:00:00Z");
const ago = (min: number) => new Date(NOW.getTime() - min * 60000).toISOString();
const acct = (o: Partial<AiFleetAccount> & { account_id: string }): AiFleetAccount => ({
  display_name: o.account_id, provider: "x", models: [], billing_mode: "flat", monthly_cost_usd: 0, status: "ok",
  remaining_pct: 50, balance_usd: null, credits_remaining: null, primary_window: null, windows: [], resets_at: null,
  source: "collector", collector_machine: "studio", detail: null, is_primary: true, last_synced_at: ago(5), ...o,
});

describe("AI_FLEET_DDL", () => {
  it("has all 5 additive CREATE TABLE IF NOT EXISTS statements", () => {
    for (const t of ["ai_fleet_accounts", "ai_fleet_daily_usage", "ai_fleet_sync_requests", "ai_fleet_reauth_sessions", "ai_fleet_alert_state"])
      expect(AI_FLEET_DDL.some((s) => s.includes(`CREATE TABLE IF NOT EXISTS ${t} (`))).toBe(true);
    expect(AI_FLEET_DDL).toHaveLength(5);
    expect(AI_FLEET_DDL.join(" ")).not.toMatch(/\b(DROP|ALTER|DELETE|TRUNCATE)\b/i);
  });
});

describe("computeEffectiveStatus", () => {
  it("flags stale, deepseek low, primary low", () => {
    expect(computeEffectiveStatus(acct({ account_id: "a", last_synced_at: ago(ACCOUNT_STALE_MINUTES + 1) }), NOW)).toBe("stale");
    expect(computeEffectiveStatus(acct({ account_id: "deepseek", provider: "deepseek", remaining_pct: null, balance_usd: 3 }), NOW)).toBe("low");
    expect(computeEffectiveStatus(acct({ account_id: "a", remaining_pct: 10 }), NOW)).toBe("low");
    expect(computeEffectiveStatus(acct({ account_id: "a", remaining_pct: 10, is_primary: false }), NOW)).toBe("ok");
  });
});

describe("computeBestAvailableLane", () => {
  it("prioritizes healthy Perplexity Pro", () => {
    const l = computeBestAvailableLane([acct({ account_id: "claude", remaining_pct: 90 }), acct({ account_id: "perplexity_pro", remaining_pct: 30 })], NOW);
    expect(l?.account_id).toBe("perplexity_pro");
  });
  it("uses Perplexity Pro with credits even when pct low", () => {
    expect(computeBestAvailableLane([acct({ account_id: "perplexity_pro", remaining_pct: null, credits_remaining: 100 })], NOW)?.account_id).toBe("perplexity_pro");
  });
  it("falls back to highest headroom and skips stale/needs_reauth", () => {
    const l = computeBestAvailableLane([
      acct({ account_id: "perplexity_pro", status: "needs_reauth", remaining_pct: 99 }),
      acct({ account_id: "codex_plus", remaining_pct: 95, last_synced_at: ago(200) }),
      acct({ account_id: "claude", remaining_pct: 60 }), acct({ account_id: "agy", remaining_pct: 40 }),
    ], NOW);
    expect(l?.account_id).toBe("claude");
  });
  it("uses deepseek with balance >= 10, else null", () => {
    expect(computeBestAvailableLane([acct({ account_id: "deepseek", provider: "deepseek", remaining_pct: null, balance_usd: 12 })], NOW)?.account_id).toBe("deepseek");
    expect(computeBestAvailableLane([acct({ account_id: "deepseek", provider: "deepseek", remaining_pct: null, balance_usd: 8 })], NOW)).toBeNull();
  });
});

describe("computeAlertTriggers", () => {
  it("fires for deepseek <$5, primary <15%, needs_reauth; ignores healthy & non-primary", () => {
    const a = computeAlertTriggers([
      acct({ account_id: "deepseek", provider: "deepseek", remaining_pct: null, balance_usd: 4.2 }),
      acct({ account_id: "claude", remaining_pct: 10 }),
      acct({ account_id: "codex_biz1", status: "needs_reauth" }),
      acct({ account_id: "agy", remaining_pct: 5, is_primary: false }),
      acct({ account_id: "codex_plus", remaining_pct: 80 }),
    ]);
    expect(a.map((x) => x.key).sort()).toEqual(["claude:low_quota", "codex_biz1:needs_reauth", "deepseek:low_balance"]);
  });
});

describe("computeSyncCooldownRemaining", () => {
  it("enforces 60s cooldown", () => {
    expect(computeSyncCooldownRemaining(null, NOW)).toBe(0);
    expect(computeSyncCooldownRemaining(NOW.toISOString(), NOW)).toBe(SYNC_COOLDOWN_SECONDS);
    expect(computeSyncCooldownRemaining(new Date(NOW.getTime() - 6000), NOW)).toBe(54);
    expect(computeSyncCooldownRemaining(new Date(NOW.getTime() - 60000), NOW)).toBe(0);
    expect(computeSyncCooldownRemaining(new Date(NOW.getTime() - 3600000), NOW)).toBe(0);
    expect(computeSyncCooldownRemaining(new Date(NOW.getTime() + 600000), NOW)).toBe(60);
  });
});

describe("computeSystemHealth", () => {
  const beats = [{ machine_id: "studio", last_seen: ago(0.5) }, { machine_id: "rogster", last_seen: ago(1) }];
  it("green when all healthy", () => {
    const h = computeSystemHealth({ heartbeats: beats, portfolioSyncedAt: ago(2), aiAccounts: [acct({ account_id: "claude" })], now: NOW });
    expect(h.overall).toBe("green");
    expect(h.pillars.map((p) => p.name)).toEqual(["Watchers", "Robinhood Sync", "AI Accounts"]);
    expect(h.jump_target).toBeNull();
  });
  it("amber stale heartbeat -> Fleet/machines", () => {
    // Primary machine (ROGSTER) stale -> amber. (A stale PROLED is optional standby and no longer degrades Watchers.)
    const h = computeSystemHealth({ heartbeats: [{ machine_id: "studio", last_seen: ago(0.5) }, { machine_id: "rogster", last_seen: ago(30) }], portfolioSyncedAt: ago(2), aiAccounts: [acct({ account_id: "claude" })], now: NOW });
    expect(h.overall).toBe("amber");
    expect(h.jump_target).toMatchObject({ tab: "Fleet", subtab: "machines" });
  });
  it("stale Robinhood -> Portfolio", () => {
    // Noon ET, mid-session: a 45-minute-old push is overdue. (At 10:00 ET it would be a pre-open push inside the open grace.)
    const noon = new Date("2026-12-28T17:00:00Z"), before = (min: number) => new Date(noon.getTime() - min * 60000).toISOString();
    const h = computeSystemHealth({ heartbeats: [{ machine_id: "studio", last_seen: before(0.5) }, { machine_id: "rogster", last_seen: before(1) }],
      portfolioSyncedAt: before(45), aiAccounts: [acct({ account_id: "claude", last_synced_at: before(5) })], now: noon });
    expect(h.overall).toBe("amber");
    expect(h.pillars.filter((p) => p.level !== "green").map((p) => p.name)).toEqual(["Robinhood Sync"]);
    expect(h.jump_target?.tab).toBe("Portfolio");
  });
  it("amber needs_reauth (non-trading-critical) -> Fleet/ai-fleet, prioritized over amber", () => {
    const h = computeSystemHealth({ heartbeats: [...beats, { machine_id: "proled", last_seen: ago(30) }], portfolioSyncedAt: ago(45),
      aiAccounts: [acct({ account_id: "codex_biz2", status: "needs_reauth" })], now: NOW });
    expect(h.overall).toBe("amber");
    expect(h.jump_target).toMatchObject({ tab: "Fleet", subtab: "ai-fleet", account_id: "codex_biz2" });
  });
  it("amber deepseek < $5", () => {
    const h = computeSystemHealth({ heartbeats: beats, portfolioSyncedAt: ago(2), aiAccounts: [acct({ account_id: "deepseek", provider: "deepseek", remaining_pct: null, balance_usd: 2 })], now: NOW });
    expect(h.overall).toBe("amber");
    expect(h.jump_target?.account_id).toBe("deepseek");
  });
});

describe("buildSevenDaySparkline", () => {
  it("always returns 7 ordered ET days", () => {
    const pts = buildSevenDaySparkline([{ account_id: "a", usage_date: "2026-12-28", used_pct: 40 }, { account_id: "a", usage_date: "2026-12-25", spend_usd: 1.5 }, { account_id: "b", usage_date: "2026-12-27", used_pct: 9 }], "a", NOW);
    expect(pts.map((p) => p.date)).toEqual(["2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27", "2026-12-28"]);
    expect(pts[6].used_pct).toBe(40); expect(pts[3].spend_usd).toBe(1.5); expect(pts[5].used_pct).toBe(0);
    expect(buildSevenDaySparkline([], "z", NOW)).toHaveLength(7);
  });
  it("uses ET date near midnight UTC", () => {
    expect(buildSevenDaySparkline([], "a", new Date("2026-12-29T02:00:00Z"))[6].date).toBe("2026-12-28");
  });
});

describe("computeSpendSummary & formatters", () => {
  it("splits paid vs flat and nets P&L", () => {
    const s = computeSpendSummary([
      acct({ account_id: "claude", monthly_cost_usd: 200 }), acct({ account_id: "codex_plus", monthly_cost_usd: 20 }),
      acct({ account_id: "deepseek", provider: "deepseek", billing_mode: "paygo", monthly_cost_usd: 3.5, balance_usd: 7.25 }),
    ], 500);
    expect(s).toEqual({ paid_api_month_usd: 3.5, flat_subs_month_usd: 220, total_ai_month_usd: 223.5, trading_pnl_month_usd: 500, net_after_ai_usd: 276.5, deepseek_balance_usd: 7.25 });
    expect(computeSpendSummary([], null).net_after_ai_usd).toBeNull();
  });
  it("formats reset countdown and relative sync", () => {
    expect(formatResetCountdown(new Date(NOW.getTime() + (2 * 60 + 15) * 60000).toISOString(), NOW)).toBe("Resets in 2h 15m");
    expect(formatResetCountdown(new Date(NOW.getTime() + 50 * 3600000).toISOString(), NOW)).toBe("Resets in 2d 2h");
    expect(formatResetCountdown(ago(1), NOW)).toBe("Resetting now");
    expect(formatResetCountdown(null, NOW)).toBe("Reset unknown");
    expect(formatRelativeSync(ago(7), NOW)).toBe("7m ago");
    expect(formatRelativeSync(null, NOW)).toBe("never");
  });
});

describe("defaultReauthSupport", () => {
  it("CLI-supported accounts", () => {
    for (const id of ["perplexity_pro", "claude", "codex_plus", "codex_biz1", "codex_biz2", "agy"]) expect(defaultReauthSupport(id).supported).toBe(true);
  });
  it("manual accounts carry verification URLs", () => {
    const d = defaultReauthSupport("deepseek"), x = defaultReauthSupport("xultra");
    expect(d.supported).toBe(false); expect(!d.supported && d.verification_url).toBe("https://platform.deepseek.com/top_up");
    expect(!x.supported && x.verification_url).toBe("https://x.com/i/premium_sign_up");
    expect(defaultReauthSupport("mystery").method).toBe("manual");
  });
});
