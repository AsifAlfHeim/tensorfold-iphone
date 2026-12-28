/** Regression cover for the P0 items in the Dec 27 audit. */
import { describe, expect, it } from "vitest";
import { computeHouseMoneyScaleOut, PARTIAL_TRIM_LABEL, RISK_FREE_LABEL } from "@/lib/houseMoney";
import { closeoutCountdown } from "@/lib/hub";
import { legLabel, normalizeLeg, normalizePositionRow } from "@/lib/options";
import { flatCloseoutCountdown } from "@/lib/optionsPayoff";
import { ACTIVE_STRATEGIES, GUARDRAILS, INDICATORS, PARKED_STRATEGIES, PLAYBOOK_GUIDE } from "@/lib/playbookGuide";
import { strategyTopic, topics } from "../components/playbookData";

describe("leg labels and aliases", () => {
  it("never prints undefined for incomplete legs", () => {
    for (const l of [{}, { side: "sell", qty: 1, strike: 598, option_type: "put", entry_price: 1.42 }])
      expect(legLabel(l)).not.toMatch(/undefined|null|NaN/);
    expect(legLabel({ strike: 598 })).not.toContain("598C"); // unknown right is never shown as a call
  });
  it("reads expiration/exp, type, action and quantity aliases", () => {
    for (const key of ["expiry", "expiration", "exp", "expiration_date"])
      expect(normalizeLeg({ [key]: "2027-01-15", strike: 595, type: "P", action: "STO", quantity: "2" }))
        .toMatchObject({ expiry: "2027-01-15", option_type: "put", side: "sell", qty: 2 });
    const row = normalizePositionRow({ symbol: "SPY", legs: [{ exp: "2027-01-15", strike: 595, right: "put", side: "short" }], qty: 1 });
    expect((row.legs as unknown[])[0]).toMatchObject({ expiry: "2027-01-15", option_type: "put", side: "sell" });
  });
});

describe("House-Money status", () => {
  const base = { qty: 1, avg_entry: 1.4, is_option: true, scaled_out: true };
  it("a trim without confirmed cost recovery is only a partial trim", () => {
    for (const initial_cost_recovered of [false, null, undefined])
      expect(computeHouseMoneyScaleOut({ ...base, initial_cost_recovered }))
        .toMatchObject({ eligible: true, risk_free_runner: false, status: "partial_trim", label: PARTIAL_TRIM_LABEL, remaining_runners: 1 });
  });
  it("confirmed recovery keeps a 1-contract risk-free runner visible", () => {
    expect(computeHouseMoneyScaleOut({ ...base, initial_cost_recovered: true }))
      .toMatchObject({ eligible: true, risk_free_runner: true, status: "risk_free_runner", label: RISK_FREE_LABEL, remaining_runners: 1 });
  });
});

describe("3:20 PM ET closeout", () => {
  it("uses one clock for the hub and payoff views", () => {
    const at = new Date("2026-12-22T19:00:00Z"); // 2:00 PM ET
    expect(closeoutCountdown(at)).toMatchObject({ state: "counting", seconds: 4800 });
    expect(flatCloseoutCountdown(at).seconds).toBe(4800);
    expect(closeoutCountdown(new Date("2026-12-22T20:16:00Z")).state).toBe("counting"); // 3:16 PM
    expect(closeoutCountdown(new Date("2026-12-22T20:20:00Z")).state).toBe("flatten");
  });
});

describe("Playbook Guide completeness", () => {
  it("has 11 indicators, 4 active and 7 parked strategies, and the guardrails", () => {
    expect(INDICATORS.map((x) => x.id)).toEqual(["vwap", "orb", "ema_9_20", "rsi_14", "macd", "rvol", "atr", "vix", "greeks", "confluence", "internals"]);
    expect(ACTIVE_STRATEGIES).toHaveLength(4);
    expect(PARKED_STRATEGIES).toHaveLength(7);
    expect(PARKED_STRATEGIES.every((x) => x.whyParked && x.promotion)).toBe(true);
    expect(GUARDRAILS.map((x) => x.id)).toEqual(expect.arrayContaining(["max_risk_per_trade", "preservation_ladder", "daily_loss_cap", "daily_trade_limit", "hard_flat_closeout"]));
  });
  it("the on-screen guide shows every entry and popover ids resolve", () => {
    expect(topics.map((t) => t.title)).toEqual(PLAYBOOK_GUIDE.map((x) => x.title));
    const ids = new Set(topics.map((t) => t.id));
    expect(ids.size).toBe(topics.length);
    for (const id of ["vwap", "orb", "ema", "rsi", "macd", "rvol", "atr", "vix", "greeks", "confluence", "internals", "credit", "debit", "momentum", "breakout", "trend", "reclaim", "oco", "scalp", "far-credit", "sleeve", "risk", "daily", "slots", "flat"])
      expect(ids.has(id), id).toBe(true);
    expect(ids.has(strategyTopic("something else"))).toBe(true);
  });
});
