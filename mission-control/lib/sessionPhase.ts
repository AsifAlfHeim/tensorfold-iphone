import { etClock, flatLabel, flatSecs, isTradingDay, closeSecs } from "./marketCalendar";

export type PhaseId = "pre" | "open_drive" | "prime" | "midday" | "closeout" | "after" | "closed";
export const PHASES: { id: Exclude<PhaseId, "closed">; label: string }[] = [
  { id: "pre", label: "Pre-Market" }, { id: "open_drive", label: "Open Drive" }, { id: "prime", label: "Prime" },
  { id: "midday", label: "Midday" }, { id: "closeout", label: "3:20 PM Closeout" }, { id: "after", label: "After-Hours" },
];
export function phasesFor(now: Date) {
  const label = flatLabel(etClock(now).date).replace(" ET", " Closeout");
  return PHASES.map(p => p.id === "closeout" ? { ...p, label } : p);
}
const H = 3600;
/** Phase boundaries in ET seconds-of-day. Closeout runs from flat time to the close. */
export function phaseBounds(date: string): [PhaseId, number, number][] {
  const flat = flatSecs(date), close = closeSecs(date);
  return [["pre", 4 * H, 9.5 * H], ["open_drive", 9.5 * H, 10 * H], ["prime", 10 * H, 11.5 * H],
    ["midday", 11.5 * H, flat], ["closeout", flat, close], ["after", close, 20 * H]];
}
export type SessionPhase = { id: PhaseId; label: string; index: number; progressPct: number; secondsToNext: number | null; nextLabel: string | null; dayProgressPct: number };

export function sessionPhase(now: Date): SessionPhase {
  const { date, secs } = etClock(now);
  if (!isTradingDay(date)) return { id: "closed", label: "Market Closed", index: -1, progressPct: 0, secondsToNext: null, nextLabel: null, dayProgressPct: 0 };
  const b = phaseBounds(date), phases = phasesFor(now);
  const start = b[0][1], end = b[b.length - 1][2];
  const day = Math.max(0, Math.min(100, ((secs - start) / (end - start)) * 100));
  if (secs < start) return { id: "closed", label: "Overnight", index: -1, progressPct: 0, secondsToNext: Math.round(start - secs), nextLabel: "Pre-Market", dayProgressPct: 0 };
  for (let i = 0; i < b.length; i++) {
    const [id, s, e] = b[i];
    if (secs >= s && secs < e) return {
      id, label: phases[i].label, index: i, progressPct: Math.round(((secs - s) / (e - s)) * 1000) / 10,
      secondsToNext: Math.ceil(e - secs), nextLabel: phases[i + 1]?.label ?? "Closed", dayProgressPct: Math.round(day * 10) / 10,
    };
  }
  return { id: "closed", label: "Closed", index: PHASES.length, progressPct: 100, secondsToNext: null, nextLabel: null, dayProgressPct: 100 };
}
export const countdown = (s: number | null) => s == null ? "—" : `${Math.floor(s / 3600) ? Math.floor(s / 3600) + "h " : ""}${String(Math.floor((s % 3600) / 60)).padStart(2, "0")}m ${String(s % 60).padStart(2, "0")}s`;
