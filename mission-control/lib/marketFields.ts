// Client-safe: do not import ./http here (it pulls next/server and node:crypto into the browser bundle).
const isObj = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const num = (v: unknown): number | null => {
  if (v === null || v === undefined || v === "" || typeof v === "boolean") return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};

const LABELS: Record<string, string> = {
  calm_range: "Calm/Range", trend_catalyst: "Trend/Catalyst", brokerage_manager: "Brokerage Manager",
  above_orb: "Above ORB", below_orb: "Below ORB", inside_orb: "Inside ORB", off_hours: "Off-Hours", open_drive: "Open Drive",
  pre_market: "Pre-Market", post_close: "Post-Close", after_hours: "After-Hours", risk_on: "Risk-On", risk_off: "Risk-Off",
};
const ACRONYMS = new Set(["orb", "ema", "rsi", "vwap", "macd", "rvol", "atr", "vix", "etf", "oco", "spy", "qqq", "dte", "0dte", "iv", "atm", "otm", "itm", "et", "pnl"]);

/** Raw enum / snake_case key -> display label. Existing prose and Title Case pass through; null -> "". */
export function humanizeLabel(raw: unknown): string {
  if (raw === null || raw === undefined) return "";
  const s = String(raw).trim();
  const hit = LABELS[s.toLowerCase().replace(/[\s\-/]+/g, "_")];
  if (hit) return hit;
  if (!s.includes("_") && !/^[a-z0-9]+$/.test(s)) return s;
  return s.split(/[_\s]+/).filter(Boolean)
    .map((w) => (ACRONYMS.has(w.toLowerCase()) ? w.toUpperCase() : w[0].toUpperCase() + w.slice(1).toLowerCase())).join(" ");
}

/** Confidence as whole percentage points: (0,1] is a fraction (0.78 -> 78), larger values are already percent. Clamped 0..100. */
export function normalizeConfidence(v: unknown): number | null {
  const c = num(v);
  if (c === null) return null;
  return Math.min(100, Math.max(0, Math.round(c > 0 && c <= 1 ? c * 100 : c)));
}
/** Confidence as the 0..1 fraction the news/catalyst contract uses (78 -> 0.78). */
export function confidenceFraction(v: unknown): number | null {
  const c = num(v);
  if (c === null) return null;
  return Math.min(1, Math.max(0, c > 1 ? c / 100 : c));
}

/** { line, signal, histogram } with finite numbers, else null. */
export function parseMacd(v: unknown): { line: number; signal: number; histogram: number } | null {
  if (!isObj(v)) return null;
  const line = num(v.line), signal = num(v.signal);
  const histogram = num(v.histogram) ?? (line !== null && signal !== null ? line - signal : null);
  return line === null || signal === null || histogram === null ? null : { line, signal, histogram };
}

/** { support: number[], resistance: number[] }, dropping non-numeric entries, else null. */
export function parseKeyLevels(v: unknown): { support: number[]; resistance: number[] } | null {
  if (!isObj(v)) return null;
  const arr = (x: unknown) => (Array.isArray(x) ? x.map(num).filter((n): n is number => n !== null) : []);
  return { support: arr(v.support), resistance: arr(v.resistance) };
}
