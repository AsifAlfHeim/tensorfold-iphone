import { closeSecs, etClock, isTradingDay, OPEN_SECS } from "./marketCalendar";

export type GateReason = "test_bypass" | "us_market_hours" | "outside_us_market_hours";

/** Forward from five minutes before the open through the minute 30 minutes before close. */
export function isUsMarketHours(now: Date = new Date()): boolean {
  const { date, secs } = etClock(now);
  return isTradingDay(date) && secs >= OPEN_SECS - 5 * 60 && secs < closeSecs(date) - 29 * 60;
}

export function shouldForwardToGrok(eventType: string, now: Date = new Date()): { allowed: boolean; reason: GateReason } {
  if (eventType === "test") return { allowed: true, reason: "test_bypass" };
  return isUsMarketHours(now)
    ? { allowed: true, reason: "us_market_hours" }
    : { allowed: false, reason: "outside_us_market_hours" };
}
