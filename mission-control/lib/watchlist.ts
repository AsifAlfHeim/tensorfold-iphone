/** Core symbols are always watched and can never be removed. */
export const CORE_SYMBOLS = ["SPY", "QQQ", "VIX"] as const;
export const TICKER_RE = /^[A-Z][A-Z0-9.\-]{0,9}$/;

export const isCoreSymbol = (s: unknown) => typeof s === "string" && (CORE_SYMBOLS as readonly string[]).includes(s.trim().toUpperCase());

/** Uppercased, validated ticker or null. */
export function normalizeTicker(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const s = v.trim().toUpperCase();
  return TICKER_RE.test(s) ? s : null;
}

/** SPY, QQQ, VIX first, then alphabetical. */
export function orderWatchlist<T extends { symbol?: unknown }>(rows: T[]): T[] {
  const rank = (s: unknown) => { const i = (CORE_SYMBOLS as readonly unknown[]).indexOf(s); return i < 0 ? 3 : i; };
  return [...rows].sort((a, b) => rank(a.symbol) - rank(b.symbol) || String(a.symbol).localeCompare(String(b.symbol)));
}

/** Ordered symbol list that always contains the core symbols. */
export function watchlistSymbols(rows: { symbol?: unknown }[]): string[] {
  const set = new Set<string>(CORE_SYMBOLS);
  for (const r of rows) if (typeof r.symbol === "string" && r.symbol) set.add(r.symbol.toUpperCase());
  return orderWatchlist([...set].map((symbol) => ({ symbol }))).map((r) => r.symbol);
}
