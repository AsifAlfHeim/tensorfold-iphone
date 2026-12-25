import { sql } from "./db";

export const leaderboardQuery = () => sql()`
  SELECT s.id, s.name, s.parked,
    COUNT(t.id) FILTER (WHERE t.closed_at IS NOT NULL)::int AS trades,
    COALESCE(SUM(t.pnl), 0)::float AS pnl,
    COALESCE(AVG((t.pnl > 0)::int) FILTER (WHERE t.closed_at IS NOT NULL), 0)::float AS win_rate
  FROM shadow_strategies s LEFT JOIN shadow_trades t ON t.strategy_id = s.id
  GROUP BY s.id ORDER BY pnl DESC LIMIT 20`;
