"use client";
import { useEffect, useRef, useState } from "react";
import { addDays, etClock, isTradingDay, OPEN_SECS } from "@/lib/marketCalendar";

export type Session = "pre" | "regular" | "post" | "overnight" | "closed";
/** Client-safe mirror of lib/marketBars currentSession (that module pulls in the DB client). */
export function sessionAt(now: Date): Session {
  const { date, secs } = etClock(now);
  const s = secs >= 4 * 3600 && secs < OPEN_SECS ? "pre" : secs >= OPEN_SECS && secs < 16 * 3600 ? "regular" : secs >= 16 * 3600 && secs < 20 * 3600 ? "post" : "overnight";
  if (s === "overnight") return isTradingDay(secs >= 20 * 3600 ? addDays(date, 1) : date) ? "overnight" : "closed";
  return isTradingDay(date) ? s : "closed";
}

export function useSession(): Session | null {
  const [s, setS] = useState<Session | null>(null);
  useEffect(() => { const t = () => setS(sessionAt(new Date())); t(); const id = setInterval(t, 30000); return () => clearInterval(id); }, []);
  return s;
}
/** Returns "tick-up" | "tick-down" | "" for 350ms after the value changes. Never flashes when the market is closed. */
export function useTickFlash(value: number | null | undefined, closed = false) {
  const prev = useRef<number | null | undefined>(value);
  const [cls, setCls] = useState("");
  useEffect(() => {
    const p = prev.current; prev.current = value;
    if (closed || p == null || value == null || !Number.isFinite(p) || !Number.isFinite(value) || p === value) return;
    setCls(value > p ? "tick-up" : "tick-down");
    const t = setTimeout(() => setCls(""), 350); return () => clearTimeout(t);
  }, [value, closed]);
  return cls;
}
export function FlashValue({ value, text, closed }: { value: number | null | undefined; text: string; closed?: boolean }) {
  const cls = useTickFlash(value, closed);
  return <span className={`tick ${cls}`}>{text}</span>;
}
const LABEL: Record<string, [string, string]> = { regular: ["LIVE", "live"], pre: ["EXTENDED", "ext"], post: ["EXTENDED", "ext"], overnight: ["OVERNIGHT", "ovn"], closed: ["CLOSED", "closed"] };
export function SessionPill() {
  const s = useSession();
  const [label, cls] = LABEL[s ?? "closed"] ?? LABEL.closed;
  return <span className={`sess-pill ${cls}`} aria-label={`Market session ${label}`}><i />{s ? label : "—"}</span>;
}
