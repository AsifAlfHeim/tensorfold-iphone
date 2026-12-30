import { FIRST_SYNC_GRACE_MINUTES, OPEN_SECS, closeSecs, etClock, etInstant, isRegularHours, isTradingDay, latestSession } from "./marketCalendar";
import { ROBINHOOD_STALE_MINUTES } from "./aiFleet";
import { DAILY_LOSS_CAP_PCT } from "./preservationLadder";

export type Account = {
  account_mask: string; total_equity: number; cash: number; buying_power: number;
  day_realized_pnl: number; day_unrealized_pnl: number; open_positions_count: number;
  daily_trades_count: number; daily_trades_limit: number;
  max_risk_per_trade_pct: number; daily_loss_cap_pct: number; updated_at?: string | null;
  /** Risk inputs the last sync omitted; their stored value is a placeholder 0. */
  missing_risk_fields?: string[];
};

const r2 = (x: number) => Math.round(x * 100) / 100;
const numOrNull = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
const clamp = (x: number) => Math.min(100, Math.max(0, x));

export const LADDER = [
  { target: 1000, risk_label: "$1K milestone" },
  { target: 5000, risk_label: "$5K milestone" },
] as const;

/** Policy ceiling: a configured limit may tighten the rule, never loosen it. Missing or invalid values fall back to the ceiling; 0 means zero tolerance. */
export const policyPct = (configured: unknown, ceiling: number) => {
  const v = numOrNull(configured);
  return v === null || v < 0 ? ceiling : Math.min(v, ceiling);
};
/** Session-opening equity: current equity with today's P&L backed out, so the loss cap does not shrink as losses grow. */
export const sessionOpenEquity = (equity: number, dayPnl: number) => r2(Math.max(0, equity - dayPnl));


/**
 * True when the stored daily figures (day realized/unrealized P&L, daily trade count) belong to today's ET
 * trading day. They reset when the ET date rolls over and stay reset until today's 9:30 ET session start,
 * and on weekends/holidays. A snapshot taken before today's open never carries today's figures.
 */
export function dailyFiguresAreCurrent(updatedAt: string | null | undefined, now = new Date()): boolean {
  if (!updatedAt) return true;
  const at = new Date(updatedAt);
  if (!Number.isFinite(at.getTime())) return false;
  const cur = etClock(now), snap = etClock(at);
  if (!isTradingDay(cur.date) || cur.secs < OPEN_SECS) return false;
  return snap.date === cur.date && snap.secs >= OPEN_SECS;
}

/** Account view with prior-day daily figures reset to 0 for the new ET trading day. */
export function scopeAccountToTradingDay<T extends Account>(a: T, now = new Date()): T & { daily_reset?: boolean } {
  if (dailyFiguresAreCurrent(a.updated_at, now)) return a;
  // The omitted-input flags describe the old day's figures, which are no longer used.
  return { ...a, day_realized_pnl: 0, day_unrealized_pnl: 0, daily_trades_count: 0, missing_risk_fields: [], daily_reset: true };
}

export function computeRiskMeters(input: Account, now = new Date()) {
  const a = scopeAccountToTradingDay(input, now);
  const eq = Number(a.total_equity);
  // Dec 28: no per-trade cap. Report the configured value (100 = full buying power) instead of clamping to the old 25% tier.
  const cfgRisk = numOrNull(a.max_risk_per_trade_pct);
  const riskPct = cfgRisk !== null && cfgRisk > 0 ? cfgRisk : 100;
  // A stored 24% is the retired pre-Dec-28 default; the standing cap is 25% unless configured tighter than 24% or between 24 and 25.
  const rawCap = numOrNull(a.daily_loss_cap_pct);
  const capPct = rawCap === 24 ? DAILY_LOSS_CAP_PCT : policyPct(a.daily_loss_cap_pct, DAILY_LOSS_CAP_PCT);
  const dayPnl = Number(a.day_realized_pnl ?? 0) + Number(a.day_unrealized_pnl ?? 0);
  const openEq = sessionOpenEquity(eq, dayPnl);
  const capUsd = r2((openEq * capPct) / 100);
  const drawdown = r2(Math.max(0, -dayPnl));
  const limit = Number(a.daily_trades_limit ?? 2);
  const count = Number(a.daily_trades_count ?? 0);
  const missing = a.missing_risk_fields ?? [];
  const at = a.updated_at ? new Date(a.updated_at) : null;
  // Prior-day figures are reset (not "stale"): today's loss cap starts unused. But once the first sync of the day is
  // overdue, today's real P&L is unknown, so a full cap must not be presented as fact.
  const reset = (a as { daily_reset?: boolean }).daily_reset === true;
  const cur = etClock(now);
  const firstSyncOverdue = isTradingDay(cur.date) && cur.secs > OPEN_SECS + FIRST_SYNC_GRACE_MINUTES * 60;
  const atMs = at !== null && Number.isFinite(at.getTime()) ? at.getTime() : null;
  const inSession = isRegularHours(now);
  const session = latestSession(now);
  const intradayStale = inSession && atMs !== null && now.getTime() - atMs > ROBINHOOD_STALE_MINUTES * 60000;
  const stoppedBeforeClose = !inSession && atMs !== null && etClock(at!).date === session
    && etInstant(session, closeSecs(session)) - atMs > ROBINHOOD_STALE_MINUTES * 2 * 60000;
  const stale = reset
    ? firstSyncOverdue
    : atMs !== null && (etClock(at!).date < session || intradayStale || stoppedBeforeClose);

  const tier = eq >= 5000 ? 2 : eq >= 1000 ? 1 : 0;
  const tierNames = ["Growth", "Tier 1: $1,000 milestone", "Tier 2: $5,000 preservation milestone"];
  const next = tier < LADDER.length ? LADDER[tier as 0 | 1] : null;
  return {
    max_risk_per_trade: { pct: riskPct, usd: r2((eq * riskPct) / 100) },
    daily_loss_cap: {
      pct: capPct, cap_usd: capUsd, drawdown_usd: drawdown,
      used_pct: capUsd > 0 ? r2(clamp((drawdown / capUsd) * 100)) : drawdown > 0 ? 100 : 0,
      breached: capUsd > 0 ? drawdown >= capUsd : drawdown > 0,
      session_open_equity: openEq,
    },
    /** False when today's numbers are incomplete or from an earlier session: show "Risk unavailable", not "OK". */
    available: missing.length === 0 && !stale, stale, missing_fields: missing,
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

export type GrokBotPnL = {
  total_pnl: number;
  realized_pnl: number;
  unrealized_pnl: number;
  closed_trades_count: number;
  open_positions_count: number;
  wins: number;
  losses: number;
  win_rate_pct: number | null;
  excludes_deposits: true;
};
export type GrokBotAggregate = { closed_trades_count: number; realized_pnl: number; wins: number; losses: number };

const CLOSED_OUTCOMES = ["win", "loss", "breakeven"];
/** Closed realized trade: finite pnl, not 'open', and some close evidence (closed_at, a final outcome, or an exit price). */
export function isClosedTrade(t: Row): boolean {
  const pnl = numOrNull(t.pnl);
  const outcome = t.outcome == null ? undefined : String(t.outcome).toLowerCase();
  if (pnl === null || outcome === "open") return false;
  return Boolean(t.closed_at) || (outcome !== undefined && CLOSED_OUTCOMES.includes(outcome)) || (t.exit_price !== null && t.exit_price !== undefined);
}
/** Aggregate closed trades from rows (fallback when the SQL aggregate is unavailable). */
export function aggregateClosedTrades(trades: Row[]): GrokBotAggregate {
  const closed = trades.filter(isClosedTrade).map((t) => Number(t.pnl));
  return { closed_trades_count: closed.length, realized_pnl: r2(closed.reduce((s, x) => s + x, 0)),
    wins: closed.filter((x) => x > 0).length, losses: closed.filter((x) => x < 0).length };
}

/** Bot trade P&L: realized closed trades + unrealized open positions. Deposits/cashflows are never inputs. */
export function computeGrokBotPnL(input: { trades?: Row[]; aggregate?: GrokBotAggregate | null; open_positions?: Row[]; account?: Pick<Account, "open_positions_count" | "day_unrealized_pnl"> | null }): GrokBotPnL {
  const agg = input.aggregate ?? aggregateClosedTrades(input.trades ?? []);
  const positions = input.open_positions ?? [];
  const account = input.account ?? null;
  const live = positions.map((p) => numOrNull(p?.unrealized_pnl ?? p?.live_pnl)).filter((x): x is number => x !== null);
  const unrealized = positions.length > 0 && live.length > 0 ? live.reduce((s, x) => s + x, 0)
    : positions.length === 0 && account && Number(account.open_positions_count) > 0 ? Number(account.day_unrealized_pnl ?? 0) || 0 : 0;
  const closedCount = Number(agg.closed_trades_count) || 0;
  const wins = Number(agg.wins) || 0;
  const realized = r2(Number(agg.realized_pnl) || 0);
  const unreal = r2(unrealized);
  return {
    total_pnl: r2(realized + unreal), realized_pnl: realized, unrealized_pnl: unreal,
    closed_trades_count: closedCount,
    open_positions_count: positions.length > 0 ? positions.length : Math.max(0, Number(account?.open_positions_count ?? 0) || 0),
    wins, losses: Number(agg.losses) || 0,
    win_rate_pct: closedCount > 0 ? r2((wins / closedCount) * 100) : null,
    excludes_deposits: true,
  };
}
