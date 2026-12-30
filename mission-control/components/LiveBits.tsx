"use client";
import { useEffect, useRef, useState } from "react";
import { addDays, closeSecs, etClock, isTradingDay, OPEN_SECS } from "@/lib/marketCalendar";
import { freshnessLabel } from "@/lib/round7";

export type Session = "pre" | "regular" | "post" | "overnight" | "closed";
/** Client-safe mirror of lib/marketBars currentSession (that module pulls in the DB client). */
export function sessionAt(now: Date): Session {
  const { date, secs } = etClock(now);
  const close = closeSecs(date);
  const s = secs >= 4 * 3600 && secs < OPEN_SECS ? "pre" : secs >= OPEN_SECS && secs < close ? "regular" : secs >= close && secs < 20 * 3600 ? "post" : "overnight";
  if (s === "overnight") return isTradingDay(secs >= 20 * 3600 ? addDays(date, 1) : date) ? "overnight" : "closed";
  return isTradingDay(date) ? s : "closed";
}

export function useSession(): Session | null {
  const [s, setS] = useState<Session | null>(null);
  useEffect(() => { const t = () => setS(sessionAt(new Date())); t(); const id = setInterval(t, 30000); return () => clearInterval(id); }, []);
  return s;
}
/** Crisp tick flash duration (ms). */
export const TICK_FLASH_MS = 300;
/** Returns "tick-up" | "tick-down" | "" for 300ms after the value changes. Never flashes when the market is closed. */
export function useTickFlash(value: number | null | undefined, closed = false) {
  const prev = useRef<number | null | undefined>(value);
  const [cls, setCls] = useState("");
  useEffect(() => {
    const p = prev.current; prev.current = value;
    if (closed || p == null || value == null || !Number.isFinite(p) || !Number.isFinite(value) || p === value) return;
    setCls(value > p ? "tick-up" : "tick-down");
    const t = setTimeout(() => setCls(""), TICK_FLASH_MS); return () => clearTimeout(t);
  }, [value, closed]);
  return cls;
}
export function FlashValue({ value, text, closed }: { value: number | null | undefined; text: string; closed?: boolean }) {
  const cls = useTickFlash(value, closed);
  return <span className={`tick ${cls}`}>{text}</span>;
}
const LABEL: Record<string, [string, string]> = { regular: ["LIVE", "live"], pre: ["EXTENDED", "ext"], post: ["EXTENDED", "ext"], overnight: ["OVERNIGHT", "ovn"], closed: ["CLOSED", "closed"] };
/** Session pill; with `updatedAt`/`lastTickAt` it shows freshness ("LIVE · 4s ago") and re-renders every second. */
export function SessionPill({ updatedAt, lastTickAt, session }: { updatedAt?: string | number | null; lastTickAt?: string | number | null; session?: Session | null }) {
  const live = useSession(), s = session ?? live;
  const at = lastTickAt ?? updatedAt ?? null;
  const [now, setNow] = useState<number | null>(null);
  useEffect(() => { if (at == null) return; const t = () => setNow(Date.now()); t(); const id = setInterval(t, 1000); return () => clearInterval(id); }, [at]);
  const [label, cls] = LABEL[s ?? "closed"] ?? LABEL.closed;
  const text = !s ? "—" : at != null && now != null ? freshnessLabel(s, at, now).replace(/^● /, "") : label;
  return <span className={`sess-pill ${cls}`} aria-label={`Market session ${text}`}><i />{text}</span>;
}

/** Crisp inline SVG sparkline: green when last >= first, red otherwise, flat dim line with < 2 points. */
export function InlineSparkline({ points, width = 72, height = 22, className = "" }: { points?: number[] | null; width?: number; height?: number; className?: string }) {
  const v = (points ?? []).filter((x) => Number.isFinite(x));
  if (v.length < 2) return <svg className={`ispark flat ${className}`} width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden><line x1={1} x2={width - 1} y1={height / 2} y2={height / 2} stroke="var(--dim)" strokeWidth={1} strokeDasharray="2 3" opacity={0.6} /></svg>;
  const lo = Math.min(...v), hi = Math.max(...v), sp = hi - lo || 1, up = v.at(-1)! >= v[0];
  const d = v.map((x, i) => `${i ? "L" : "M"}${((i / (v.length - 1)) * (width - 2) + 1).toFixed(1)},${(height - 2 - ((x - lo) / sp) * (height - 4)).toFixed(1)}`).join("");
  return <svg className={`ispark ${up ? "up" : "down"} ${className}`} width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden>
    <path d={d} fill="none" stroke={up ? "var(--ok)" : "var(--bad)"} strokeWidth={1.5} strokeLinejoin="round" strokeLinecap="round" vectorEffect="non-scaling-stroke" /></svg>;
}
