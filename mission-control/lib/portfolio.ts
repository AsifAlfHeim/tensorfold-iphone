export type Account = {
  account_mask: string; total_equity: number; cash: number; buying_power: number;
  day_realized_pnl: number; day_unrealized_pnl: number; open_positions_count: number;
  daily_trades_count: number; daily_trades_limit: number;
  max_risk_per_trade_pct: number; daily_loss_cap_pct: number; updated_at?: string | null;
};

const r2 = (x: number) => Math.round(x * 100) / 100;
const clamp = (x: number) => Math.min(100, Math.max(0, x));

export const LADDER = [
  { target: 1000, risk_label: "10% risk" },
  { target: 5000, risk_label: "2-5% preservation" },
] as const;

export function computeRiskMeters(a: Account) {
  const eq = Number(a.total_equity);
  const riskPct = Number(a.max_risk_per_trade_pct ?? 25);
  const capPct = Number(a.daily_loss_cap_pct ?? 24);
  const dayPnl = Number(a.day_realized_pnl ?? 0) + Number(a.day_unrealized_pnl ?? 0);
  const capUsd = r2((eq * capPct) / 100);
  const drawdown = r2(Math.max(0, -dayPnl));
  const limit = Number(a.daily_trades_limit ?? 2);
  const count = Number(a.daily_trades_count ?? 0);

  const tier = eq >= 5000 ? 2 : eq >= 1000 ? 1 : 0;
  const tierNames = ["Growth (25% risk)", "Tier 1: $1,000 (10% risk)", "Tier 2: $5,000 (2-5% preservation)"];
  const next = tier < LADDER.length ? LADDER[tier as 0 | 1] : null;
  return {
    max_risk_per_trade: { pct: riskPct, usd: r2((eq * riskPct) / 100) },
    daily_loss_cap: {
      pct: capPct, cap_usd: capUsd, drawdown_usd: drawdown,
      used_pct: capUsd > 0 ? r2(clamp((drawdown / capUsd) * 100)) : 0,
      breached: capUsd > 0 && drawdown >= capUsd,
    },
    daily_trades: { count, limit, remaining: Math.max(0, limit - count), exhausted: count >= limit },
    ladder: {
      equity: r2(eq), current_tier: tier, current_tier_name: tierNames[tier],
      next_milestone: next ? next.target : null, next_risk_label: next ? next.risk_label : null,
      steps: LADDER.map((s) => ({ ...s, progress_pct: r2(clamp((eq / s.target) * 100)), reached: eq >= s.target })),
      progress_to_next_pct: next ? r2(clamp((eq / next.target) * 100)) : 100,
    },
  };
}

type Row = Record<string, any>;
const numOrNull = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));

/** Grades pre-move catalyst calls only against recorded actual moves. Never fabricates a score. */
export function buildPredictionScorecard(catalysts: Row[], marketBySymbol: Record<string, Row> = {}) {
  const rows = catalysts.map((c) => {
    const meta = (c.meta && typeof c.meta === "object" ? c.meta : {}) as Row;
    const predicted = numOrNull(c.predicted_move_pct);
    const dirRaw = String(c.direction ?? meta.direction ?? "").toLowerCase();
    const direction = dirRaw === "up" || dirRaw === "down" ? dirRaw
      : predicted === null || predicted === 0 ? null : predicted > 0 ? "up" : "down";
    const actual = numOrNull(c.actual_move_pct ?? meta.actual_move_pct);
    const base = {
      id: c.id, symbol: c.symbol ?? null, headline: c.headline, scored_by: c.scored_by ?? null,
      predicted_move_pct: predicted, direction,
      last_price: c.symbol && marketBySymbol[c.symbol] ? numOrNull(marketBySymbol[c.symbol].price) : null,
    };
    if (actual === null || direction === null)
      return { ...base, actual_move_pct: actual, status: "pending" as const, label: "Pending market data", direction_hit: null, error_pct: null };
    const hit = (actual > 0 && direction === "up") || (actual < 0 && direction === "down");
    return {
      ...base, actual_move_pct: actual, status: "graded" as const, label: hit ? "Hit" : "Miss",
      direction_hit: hit, error_pct: predicted === null ? null : r2(Math.abs(actual - predicted)),
    };
  });
  const graded = rows.filter((r) => r.status === "graded");
  const hits = graded.filter((r) => r.direction_hit).length;
  return {
    rows,
    summary: {
      total: rows.length, graded: graded.length, pending: rows.length - graded.length, hits,
      hit_rate_pct: graded.length ? r2((hits / graded.length) * 100) : null,
    },
  };
}
