/** Risk & Preservation Ladder: daily guardrails + equity milestone track. Pure; unknown => null, never placeholder. */
type Row = Record<string, any>;
const r2 = (x: number) => Math.round(x * 100) / 100;
const f = (v: unknown, d = 0) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? d : Number(v));
const clamp = (x: number) => Math.min(100, Math.max(0, x));

/** Dec 28 standing rule: strict 25% daily equity loss cap (realized + unrealized vs day-start equity). */
export const DAILY_LOSS_CAP_PCT = 25;
export const TIERS = [
  { id: "growth", name: "Growth", min: 0, max: 1000, riskPct: 25, riskLabel: "Growth", rule: "Under $1,000: no per-trade cap and no daily trade-count cap; 25% daily equity loss cap." },
  { id: "tier1", name: "Tier 1 · $1,000", min: 1000, max: 5000, riskPct: 10, riskLabel: "$1K milestone", rule: "$1,000-$4,999.99: growth milestone reached; keep the 25% daily equity loss cap." },
  { id: "preservation", name: "Preservation · $5,000", min: 5000, max: null, riskPct: 5, riskLabel: "$5K milestone", riskMinPct: 2, rule: "$5,000+: preservation milestone; keep the 25% daily equity loss cap." },
] as const;

export const tierFor = (equity: number) => (equity >= 5000 ? 2 : equity >= 1000 ? 1 : 0);

/** Active max risk per trade by tier: 25% < $1k, 10% $1k-$4,999.99, 2-5% (upper bound 5%) at $5k+. */
export function maxRiskPerTrade(equity: number) {
  const t = TIERS[tierFor(equity)];
  const minPct = "riskMinPct" in t ? t.riskMinPct : t.riskPct;
  return { pct: t.riskPct, minPct, usd: r2((equity * t.riskPct) / 100), minUsd: r2((equity * minPct) / 100), label: t.riskLabel };
}

export function computePreservationLadder(account: Row | null) {
  if (!account) return null;
  const equity = f(account.total_equity);
  const dayPnl = r2(f(account.day_realized_pnl) + f(account.day_unrealized_pnl));
  // Cap is fixed at the session open (equity before today's P&L) and can only be configured tighter than 25%.
  const cfg0 = f(account.daily_loss_cap_pct, DAILY_LOSS_CAP_PCT), cfg = cfg0 == 24 ? DAILY_LOSS_CAP_PCT : cfg0, capPct = cfg < 0 ? DAILY_LOSS_CAP_PCT : Math.min(cfg, DAILY_LOSS_CAP_PCT);
  const capUsd = r2((Math.max(0, equity - dayPnl) * capPct) / 100);
  const used = r2(Math.max(0, -dayPnl));
  const count = f(account.daily_trades_count), limit = f(account.daily_trades_limit, 2);
  const tier = tierFor(equity);
  const next = tier === 0 ? 1000 : tier === 1 ? 5000 : null;
  const milestones = [
    { label: "$0", value: 0, kind: "start" as const, reached: true },
    { label: "Current equity", value: r2(equity), kind: "current" as const, reached: true },
    { label: "$1,000 · 10% tier", value: 1000, kind: "milestone" as const, reached: equity >= 1000 },
    { label: "$5,000 · 2-5% preservation", value: 5000, kind: "milestone" as const, reached: equity >= 5000 },
  ];
  return {
    equity: r2(equity),
    guardrail: {
      dayPnl, dailyLossCapPct: capPct, dailyLossCapUsd: capUsd, usedRiskUsd: used,
      usedPct: capUsd > 0 ? r2(clamp((used / capUsd) * 100)) : used > 0 ? 100 : 0, remainingUsd: r2(Math.max(0, capUsd - used)),
      breached: capUsd > 0 ? used >= capUsd : used > 0,
      trades: { count, limit, remaining: Math.max(0, limit - count), exhausted: count >= limit },
      maxRisk: maxRiskPerTrade(equity),
      buyingPower: account.buying_power === null || account.buying_power === undefined ? null : f(account.buying_power),
      openPositions: f(account.open_positions_count),
      noDailyTradeCap: limit <= 0 || limit >= 10,
    },
    ladder: {
      activeTier: tier, activeTierId: TIERS[tier].id, activeTierName: TIERS[tier].name,
      nextMilestone: next, distanceToNext: next === null ? null : r2(Math.max(0, next - equity)),
      progressPct: r2(clamp((equity / 5000) * 100)),
      progressToNextPct: next === null ? 100 : r2(clamp((equity / next) * 100)),
      milestones,
      tiers: TIERS.map((t, i) => ({ id: t.id, name: t.name, min: t.min, max: t.max, riskLabel: t.riskLabel, rule: t.rule, active: i === tier, reached: equity >= t.min })),
    },
  };
}
