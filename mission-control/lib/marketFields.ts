import { isObj, num } from "./http";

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

