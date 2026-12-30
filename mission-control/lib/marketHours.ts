import { closeSecs, etClock, isTradingDay } from "./marketCalendar";

export type GateReason = "test_bypass" | "us_market_hours" | "outside_us_market_hours";

const PRE_OPEN_GATE_SECS = 9 * 3600 + 25 * 60;
const PRE_CLOSE_CUTOFF_SECS = 30 * 60;

/** True only on NYSE trading days from 09:25 ET through 30 minutes before close (15:30 ET regular, 12:30 ET half-day), inclusive of minute resolution. */
export function isUsMarketHours(now: Date = new Date()): boolean {
  const { date, secs } = etClock(now);
  if (!isTradingDay(date)) return false;
  const minuteSecs = Math.floor(secs / 60) * 60;
  return minuteSecs >= PRE_OPEN_GATE_SECS && minuteSecs <= closeSecs(date) - PRE_CLOSE_CUTOFF_SECS;
}

export function shouldForwardToGrok(eventType: string, now: Date = new Date()): { allowed: boolean; reason: GateReason } {
  if (eventType === "test") return { allowed: true, reason: "test_bypass" };
  return isUsMarketHours(now)
    ? { allowed: true, reason: "us_market_hours" }
    : { allowed: false, reason: "outside_us_market_hours" };
}
