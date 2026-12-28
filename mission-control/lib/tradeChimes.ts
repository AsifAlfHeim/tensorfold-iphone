import type { ChimeKind } from "./round7";
/** Round 7: tiny Web Audio chime synth for trade open / trim / close. Silent no-op without AudioContext. */
export const CHIME_NOTES: Record<ChimeKind, number[]> = { open: [660, 880], trim: [740, 587], close: [880, 660, 523] };
let ctx: AudioContext | null = null;
function audio(): AudioContext | null {
  if (typeof window === "undefined") return null;
  const AC = (window as unknown as { AudioContext?: typeof AudioContext; webkitAudioContext?: typeof AudioContext }).AudioContext ?? (window as any).webkitAudioContext;
  if (!AC) return null;
  try { const c = (ctx ??= new AC()); if (c.state === "suspended") void c.resume().catch(() => {}); return c; } catch { return null; }
}
/** Plays a short sine arpeggio. Returns false when audio is unavailable. */
export function playChime(kind: ChimeKind, volume = 0.08): boolean {
  const ac = audio(); if (!ac) return false;
  try {
    const t0 = ac.currentTime;
    CHIME_NOTES[kind].forEach((hz, i) => {
      const o = ac.createOscillator(), g = ac.createGain(), at = t0 + i * 0.11;
      o.type = "sine"; o.frequency.setValueAtTime(hz, at);
      g.gain.setValueAtTime(0.0001, at); g.gain.exponentialRampToValueAtTime(volume, at + 0.015); g.gain.exponentialRampToValueAtTime(0.0001, at + 0.22);
      o.connect(g).connect(ac.destination); o.start(at); o.stop(at + 0.25);
    });
    return true;
  } catch { return false; }
}
