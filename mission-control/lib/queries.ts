import { sql } from "./db";

/** Shadow paper strategies run on SPY and QQQ only; VIX is never traded. */
export const SHADOW_SYMBOLS = ["SPY", "QQQ"] as const;
export const isVixStrategy = (id: unknown) => typeof id === "string" && /:vix$/i.test(id.trim());
export const isVixSymbol = (s: unknown) => typeof s === "string" && s.trim().toUpperCase() === "VIX";

export const leaderboardQuery = () => sql()`
  SELECT s.id, s.name, s.parked,
    COUNT(t.id) FILTER (WHERE t.closed_at IS NOT NULL)::int AS trades,
    COALESCE(SUM(t.pnl), 0)::float AS pnl,
    COALESCE(AVG((t.pnl > 0)::int) FILTER (WHERE t.closed_at IS NOT NULL), 0)::float AS win_rate
  FROM shadow_strategies s
  LEFT JOIN shadow_trades t ON t.strategy_id = s.id AND UPPER(t.symbol) <> 'VIX'
  WHERE LOWER(s.id) NOT LIKE '%:vix'
  GROUP BY s.id ORDER BY pnl DESC LIMIT 20`;

/** SPY first, QQQ second, then the rest alphabetically. */
export function orderQuotes<T extends { symbol?: unknown }>(rows: T[]): T[] {
  const rank = (s: unknown) => (s === "SPY" ? 0 : s === "QQQ" ? 1 : 2);
  return [...rows].sort((a, b) => rank(a.symbol) - rank(b.symbol) || String(a.symbol).localeCompare(String(b.symbol)));
}


export const THERMAL_STATES = ["nominal", "fair", "serious", "critical"] as const;
