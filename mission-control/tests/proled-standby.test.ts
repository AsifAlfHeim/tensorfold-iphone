import { describe, expect, it } from "vitest";
import {
  computeStaleMachineAlerts, computeSystemHealth, isOptionalStandbyMachine, type AiFleetAccount,
} from "@/lib/aiFleet";

// PROLED is an optional standby machine (Dec 28, 2026): offline/stale PROLED never degrades Watchers or the
// System Health Dot, and never raises a stale-machine alert.
const NOW = new Date("2026-12-28T15:00:00Z");
const ago = (min: number) => new Date(NOW.getTime() - min * 60000).toISOString();
const claude: AiFleetAccount = {
  display_name: "claude", provider: "x", models: [], billing_mode: "flat", monthly_cost_usd: 0, status: "ok",
  remaining_pct: 80, balance_usd: null, credits_remaining: null, is_primary: false, last_synced_at: ago(5),
} as unknown as AiFleetAccount;
const health = (heartbeats: { machine_id: string; last_seen: string }[]) =>
  computeSystemHealth({ heartbeats, portfolioSyncedAt: ago(2), aiAccounts: [claude], now: NOW });
const watchers = (h: ReturnType<typeof health>) => h.pillars.find((p) => p.name === "Watchers")!;
const machine = (h: ReturnType<typeof health>, id: string) => h.machines!.find((m) => m.machine_id === id)!;

describe("optional standby classification", () => {
  it("matches the live DB id 'proled' case-insensitively, never studio/rogster", () => {
    for (const id of ["proled", "PROLED", " Proled ", "proled-mbp", "PROLED_MBP"]) expect(isOptionalStandbyMachine(id)).toBe(true);
    for (const id of ["studio", "rogster", "macbook", "m5-mbp", "", null, undefined]) expect(isOptionalStandbyMachine(id)).toBe(false);
  });
});

describe("PROLED optional standby in /api/health-summary", () => {
  it("1. Studio + ROGSTER healthy, PROLED stale -> Watchers green, dot green, no stale alerts, PROLED standby", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(0.2) }, { machine_id: "rogster", last_seen: ago(0.3) }, { machine_id: "proled", last_seen: ago(33) }]);
    expect(watchers(h).level).toBe("green");
    expect(watchers(h).detail).toContain("PROLED standby");
    expect(h.overall).toBe("green");
    expect(h.jump_target).toBeNull();
    expect(watchers(h).jump_target).toBeNull();
    expect(h.stale_machine_alerts).toEqual([]);
    expect(machine(h, "proled")).toMatchObject({ optional: true, standby: true, status: "standby" });
    expect(machine(h, "studio")).toMatchObject({ optional: false, standby: false, status: "healthy" });
  });

  it("2. Studio healthy, ROGSTER absent, PROLED stale/offline -> green, no alert", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(0.2) }, { machine_id: "proled", last_seen: ago(600) }]);
    expect(watchers(h).level).toBe("green");
    expect(h.overall).toBe("green");
    expect(h.stale_machine_alerts).toEqual([]);
    expect(machine(h, "proled").status).toBe("standby");
  });

  it("2b. Studio healthy, ROGSTER stale, PROLED stale -> amber from ROGSTER only (primary rule preserved)", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(0.2) }, { machine_id: "rogster", last_seen: ago(20) }, { machine_id: "proled", last_seen: ago(33) }]);
    expect(watchers(h).level).toBe("amber");
    expect(watchers(h).detail.startsWith("rogster stale")).toBe(true);
    expect(h.stale_machine_alerts!.map((a) => a.machine_id)).toEqual(["rogster"]);
  });

  it("3. ROGSTER healthy, Studio absent, PROLED stale -> green, no alert", () => {
    const h = health([{ machine_id: "rogster", last_seen: ago(0.3) }, { machine_id: "proled", last_seen: ago(45) }]);
    expect(watchers(h).level).toBe("green");
    expect(h.overall).toBe("green");
    expect(h.stale_machine_alerts).toEqual([]);
  });

  it("3b. ROGSTER healthy, Studio stale, PROLED stale -> amber from Studio only", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(15) }, { machine_id: "rogster", last_seen: ago(0.3) }, { machine_id: "proled", last_seen: ago(45) }]);
    expect(watchers(h).level).toBe("amber");
    expect(watchers(h).detail.startsWith("studio stale")).toBe(true);
    expect(h.stale_machine_alerts!.map((a) => a.machine_id)).toEqual(["studio"]);
  });

  it("4. Studio & ROGSTER stale, PROLED stale -> Watchers red, stale alerts for primaries only", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(15) }, { machine_id: "rogster", last_seen: ago(20) }, { machine_id: "proled", last_seen: ago(45) }]);
    expect(watchers(h).level).toBe("red");
    expect(h.overall).toBe("red");
    expect(h.stale_machine_alerts!.map((a) => a.machine_id).sort()).toEqual(["rogster", "studio"]);
  });

  it("4b. Only a stale PROLED reported -> red (no primary healthy), still no PROLED alert", () => {
    const h = health([{ machine_id: "proled", last_seen: ago(45) }]);
    expect(watchers(h).level).toBe("red");
    expect(h.stale_machine_alerts).toEqual([]);
  });

  it("4c. Primaries stale but PROLED live -> amber (primary rule preserved), PROLED healthy", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(15) }, { machine_id: "rogster", last_seen: ago(20) }, { machine_id: "proled", last_seen: ago(0.1) }]);
    expect(watchers(h).level).toBe("amber");
    expect(machine(h, "proled")).toMatchObject({ status: "healthy", standby: false });
  });

  it("5. PROLED actively heartbeating -> shown healthy/online", () => {
    const h = health([{ machine_id: "studio", last_seen: ago(0.2) }, { machine_id: "rogster", last_seen: ago(0.3) }, { machine_id: "proled", last_seen: ago(0.1) }]);
    expect(watchers(h).level).toBe("green");
    expect(watchers(h).detail).toBe("3 machines live");
    expect(machine(h, "proled")).toMatchObject({ optional: true, standby: false, status: "healthy" });
  });

  it("computeStaleMachineAlerts skips PROLED regardless of case", () => {
    expect(computeStaleMachineAlerts([{ machine_id: "PROLED", last_seen: ago(90) }], NOW)).toEqual([]);
    expect(computeStaleMachineAlerts([{ machine_id: "studio", last_seen: null }], NOW).map((a) => a.machine_id)).toEqual(["studio"]);
  });
});
