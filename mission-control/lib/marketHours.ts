export type GateReason = "test_bypass" | "us_market_hours" | "outside_us_market_hours";

const fmt = new Intl.DateTimeFormat("en-US", {
  timeZone: "America/New_York", weekday: "short", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
});

/** True only Mon–Fri 09:25–15:30 America/New_York (inclusive, minute resolution). */
export function isUsMarketHours(now: Date = new Date()): boolean {
  const p = Object.fromEntries(fmt.formatToParts(now).map((x) => [x.type, x.value]));
  if (!["Mon", "Tue", "Wed", "Thu", "Fri"].includes(p.weekday)) return false;
  const m = Number(p.hour) * 60 + Number(p.minute);
  return m >= 9 * 60 + 25 && m <= 15 * 60 + 30;
}

export function shouldForwardToGrok(eventType: string, now: Date = new Date()): { allowed: boolean; reason: GateReason } {
  if (eventType === "test") return { allowed: true, reason: "test_bypass" };
  return isUsMarketHours(now)
    ? { allowed: true, reason: "us_market_hours" }
    : { allowed: false, reason: "outside_us_market_hours" };
}
