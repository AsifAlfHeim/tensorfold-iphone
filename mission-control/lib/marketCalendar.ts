/** NYSE calendar + the single hard-flat closeout rule (3:20 PM ET). Pure and client-safe. */
export const OPEN_SECS = 9.5 * 3600;
export const CLOSE_SECS = 16 * 3600;
export const EARLY_CLOSE_SECS = 13 * 3600;
export const FLAT_SECS = 15 * 3600 + 20 * 60;
export const FLAT_LABEL = "3:20 PM ET";
const DAY_MS = 86400_000;

const etFmt = new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit",
  hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" });

/** Wall-clock America/New_York date and seconds since midnight. */
export function etClock(now: Date): { date: string; secs: number } {
  const p = Object.fromEntries(etFmt.formatToParts(now).map((x) => [x.type, x.value]));
  return { date: `${p.year}-${p.month}-${p.day}`, secs: Number(p.hour) * 3600 + Number(p.minute) * 60 + Number(p.second) };
}

/** Strict YYYY-MM-DD that survives a calendar round trip (rejects 2026-02-30). */
export function isCalendarDate(v: unknown): v is string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const ms = Date.parse(`${v}T00:00:00Z`);
  return Number.isFinite(ms) && new Date(ms).toISOString().slice(0, 10) === v;
}
export const addDays = (date: string, days: number) => new Date(Date.parse(`${date}T00:00:00Z`) + days * DAY_MS).toISOString().slice(0, 10);
export const daysBetween = (from: string, to: string) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / DAY_MS);
const dow = (date: string) => new Date(`${date}T00:00:00Z`).getUTCDay();

/** UTC instant (ms) for an ET wall-clock time, DST-aware. */
export function etInstant(date: string, secs: number): number {
  const guess = Date.parse(`${date}T00:00:00Z`) + (secs + 5 * 3600) * 1000;
  const c = etClock(new Date(guess));
  return guess + (secs - c.secs + daysBetween(c.date, date) * 86400) * 1000;
}

const iso = (y: number, m: number, d: number) => `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
const nth = (y: number, m: number, wd: number, n: number) => addDays(iso(y, m, 1), ((wd - dow(iso(y, m, 1)) + 7) % 7) + (n - 1) * 7);
const lastMonday = (y: number, m: number) => { const end = addDays(m === 12 ? iso(y + 1, 1, 1) : iso(y, m + 1, 1), -1); return addDays(end, -((dow(end) + 6) % 7)); };
function easter(y: number) {
  const a = y % 19, b = Math.floor(y / 100), c = y % 100, d = Math.floor(b / 4), e = b % 4, g = Math.floor((8 * b + 13) / 25);
  const h = (19 * a + b - d - g + 15) % 30, i = Math.floor(c / 4), k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7;
  const m = Math.floor((a + 11 * h + 22 * l) / 451), n = h + l - 7 * m + 114;
  return iso(y, Math.floor(n / 31), (n % 31) + 1);
}
const observed = (date: string) => (dow(date) === 6 ? addDays(date, -1) : dow(date) === 0 ? addDays(date, 1) : date);

const memo = new Map<number, { closed: Set<string>; early: Set<string> }>();
function year(y: number) {
  const hit = memo.get(y);
  if (hit) return hit;
  const ny = iso(y, 1, 1), thanks = nth(y, 11, 4, 4);
  const closed = new Set([
    ...(dow(ny) === 6 ? [] : [observed(ny)]), // NYSE does not observe a Saturday New Year's Day.
    nth(y, 1, 1, 3), nth(y, 2, 1, 3), addDays(easter(y), -2), lastMonday(y, 5), observed(iso(y, 6, 19)),
    observed(iso(y, 7, 4)), nth(y, 9, 1, 1), thanks, observed(iso(y, 12, 25)),
  ]);
  const early = new Set([iso(y, 7, 3), addDays(thanks, 1), iso(y, 12, 24)].filter((d) => !closed.has(d) && dow(d) !== 0 && dow(d) !== 6));
  const v = { closed, early };
  memo.set(y, v);
  return v;
}

export const isTradingDay = (date: string) => dow(date) !== 0 && dow(date) !== 6 && !year(Number(date.slice(0, 4))).closed.has(date);
/** Minutes after the 9:30 ET open before a missing first brokerage push of the day counts as overdue. */
export const FIRST_SYNC_GRACE_MINUTES = 30;
export const isEarlyClose = (date: string) => isTradingDay(date) && year(Number(date.slice(0, 4))).early.has(date);
export const closeSecs = (date: string) => (isEarlyClose(date) ? EARLY_CLOSE_SECS : CLOSE_SECS);
/** Hard-flat cutoff: 3:20 PM ET, or the same 40-minute buffer before a 1:00 PM half-day close. */
export const flatSecs = (date: string) => (isEarlyClose(date) ? EARLY_CLOSE_SECS - (CLOSE_SECS - FLAT_SECS) : FLAT_SECS);
export const flatLabel = (date: string) => (isEarlyClose(date) ? "12:20 PM ET" : FLAT_LABEL);

/** Next `count` trading dates; includes today only while today's session has not closed. */
export function nextTradingDays(now: Date, count: number): string[] {
  const { date, secs } = etClock(now);
  const out: string[] = [];
  for (let d = secs >= closeSecs(date) ? addDays(date, 1) : date; out.length < count; d = addDays(d, 1)) if (isTradingDay(d)) out.push(d);
  return out;
}

/** Most recent session that has opened (today from 9:30 ET, else the prior trading day). */
export function latestSession(now: Date): string {
  const { date, secs } = etClock(now);
  let d = secs >= OPEN_SECS ? date : addDays(date, -1);
  while (!isTradingDay(d)) d = addDays(d, -1);
  return d;
}

export type FlatClock = {
  date: string; phase: "weekend" | "holiday" | "premarket" | "counting" | "flatten" | "closed";
  seconds: number | null; cutoff: string;
};
/** One closeout clock behind every countdown on the site. */
export function flatClock(now: Date): FlatClock {
  const { date, secs } = etClock(now), cutoff = flatLabel(date), at = flatSecs(date);
  const base = { date, cutoff };
  if (dow(date) === 0 || dow(date) === 6) return { ...base, phase: "weekend", seconds: null };
  if (!isTradingDay(date)) return { ...base, phase: "holiday", seconds: null };
  if (secs < OPEN_SECS) return { ...base, phase: "premarket", seconds: null };
  if (secs >= closeSecs(date)) return { ...base, phase: "closed", seconds: null };
  return secs >= at ? { ...base, phase: "flatten", seconds: 0 } : { ...base, phase: "counting", seconds: at - secs };
}
export const hms = (left: number) => `${Math.floor(left / 3600)}h ${String(Math.floor((left % 3600) / 60)).padStart(2, "0")}m ${String(left % 60).padStart(2, "0")}s`;

/** Calendar days (fractional) until an expiry's regular close; 0 once expired. */
export const daysToExpiry = (expiry: string, now: Date) => Math.max(0, (etInstant(expiry, closeSecs(expiry)) - now.getTime()) / DAY_MS);
/** Fractional days for a bare "0 DTE": time left in today's session, or one full session when the market is closed. */
export function zeroDteDays(now: Date): number {
  const { date, secs } = etClock(now), end = closeSecs(date);
  return (isTradingDay(date) && secs < end ? end - Math.max(secs, OPEN_SECS) : CLOSE_SECS - OPEN_SECS) / 86400;
}

/** Regular US equity session right now (Mon–Fri trading days, 09:30 ET to the close, half-days honored). */
export function isRegularHours(now: Date = new Date()): boolean {
  const { date, secs } = etClock(now);
  return isTradingDay(date) && secs >= OPEN_SECS && secs < closeSecs(date);
}

/** True when the snapshot timestamp is missing/invalid, older than maxAgeMs during regular hours, or predates the latest session's close (with 15m grace) outside regular hours. */
export function isSnapshotStale(updatedAt: unknown, now: Date = new Date(), maxAgeMs = 60_000): boolean {
  if (updatedAt === null || updatedAt === undefined || updatedAt === "") return true;
  const t = new Date(updatedAt as string).getTime();
  if (!Number.isFinite(t) || t > now.getTime()) return true;
  if (isRegularHours(now)) return now.getTime() - t > maxAgeMs;
  const session = latestSession(now);
  // Outside regular hours (post-close, overnight, weekend, holiday): a quote from well before the latest close is stale.
  return t < etInstant(session, closeSecs(session)) - 15 * 60_000;
}

/** An ingest or HTTP response timestamp is not evidence of a current price. */
export function quoteTime(value: unknown, now = Date.now()): number | null {
  if (!(value instanceof Date) && typeof value !== "string") return null;
  const time = new Date(value).getTime();
  return Number.isFinite(time) && time <= now ? time : null;
}
