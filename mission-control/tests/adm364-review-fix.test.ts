import { describe, expect, it } from "vitest";
import { buildStats, type Bar } from "@/lib/marketBars";

const bar = (ts: string, close: number, over: Partial<Bar> = {}): Bar => ({ ts, open: close, high: close + 1, low: close - 1, close, volume: 100,
  vwap: close, ema9: close, ema20: close, rsi14: 50, session: "regular", ...over });

describe("stats from a stored quote newer than the newest bar", () => {
  // Regular bars from Monday Dec 28 and Tuesday Dec 29, 2026. The next session is Wednesday Dec 30.
  const intraday = [bar("2026-12-28T20:55:00Z", 100), bar("2026-12-29T20:55:00Z", 110)];
  const daily = [bar("2026-12-28T14:30:00Z", 100), bar("2026-12-29T14:30:00Z", 110)];

  it("uses a pre-market quote and measures its change from the last close", () => {
    // Before the open the watcher still counts day_change from the session before last.
    const snap = { price: 120, day_change: 20, day_change_pct: 20, rvol: 1.4, quote_as_of: "2026-12-30T13:00:00Z" };
    expect(buildStats(intraday, snap, "5m")).toMatchObject({ price: 120, day_change: 10, day_change_pct: 9.09, rvol: 1.4,
      day_high: null, day_low: null, vwap: null, ema9: 110 });
  });

  it("uses a pre-market quote dated only by when it was stored, as the watcher sends today", () => {
    const snap = { price: 120, quote_as_of: null, updated_at: new Date("2026-12-30T13:00:00Z") };
    expect(buildStats(intraday, snap, "5m")).toMatchObject({ price: 120, day_change: 10 });
  });

  it("uses an in-session quote while today's daily bar is missing", () => {
    const snap = { price: 120, day_change: 10, day_change_pct: 9.091, day_high: 121, day_low: 111, rvol: 0.8, quote_as_of: "2026-12-30T16:00:00Z" };
    expect(buildStats(daily, snap, "1d")).toMatchObject({ price: 120, day_change: 10, day_change_pct: 9.09, day_high: 121, day_low: 111, rvol: 0.8 });
  });

  it("keeps the stored change, or none, when whole sessions of bars are missing", () => {
    const at = "2026-12-31T16:00:00Z";
    expect(buildStats(daily, { price: 120, day_change: 3, day_change_pct: 2.5, quote_as_of: at }, "1d")).toMatchObject({ price: 120, day_change: 3, day_change_pct: 2.5 });
    expect(buildStats(daily, { price: 120, quote_as_of: at }, "1d")).toMatchObject({ price: 120, day_change: null, day_change_pct: null });
  });

  it("a quote stored over the weekend still belongs to Friday", () => {
    const week = [bar("2026-12-17T20:55:00Z", 100), bar("2026-12-18T20:55:00Z", 110)];
    expect(buildStats(week, { price: 110, updated_at: "2026-12-19T15:00:00Z" }, "5m")).toMatchObject({ price: 110, day_change: 10, day_high: 111 });
  });

  it("still ignores a quote older than the newest bar, on the same day or an earlier one", () => {
    const bars = [...intraday, bar("2026-12-30T15:00:00Z", 115)];
    for (const quote_as_of of ["2026-12-30T14:58:59Z", "2026-12-30T13:00:00Z", "2026-12-29T20:59:00Z"])
      expect(buildStats(bars, { price: 90, day_change: -20, rvol: 9, quote_as_of }, "5m")).toMatchObject({ price: 115, day_change: 5, rvol: null });
    expect(buildStats(bars, { price: 116, quote_as_of: "2026-12-30T14:59:00Z" }, "5m")).toMatchObject({ price: 116, day_change: 6 });
  });
});
