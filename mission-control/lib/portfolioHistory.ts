import { sql } from "./db";
import { annotatePoints, cashflowPerformance, loadCashflows, type Cashflow } from "./cashflows";
import { etInstant, latestSession } from "./marketCalendar";
import { scopeAccountToTradingDay } from "./portfolio";
import { toAccount } from "./portfolioData";

export const HISTORY_RANGES = ["1d", "1w", "1m", "all"] as const;
export type HistoryRange = (typeof HISTORY_RANGES)[number];
export const MILESTONES = [
  { label: "$1,000 milestone", value: 1000, risk_label: "$1K milestone" },
  { label: "$5,000 (preservation tier)", value: 5000, risk_label: "2-5% preservation" },
];
const DAYS: Record<HistoryRange, number | null> = { "1d": 1, "1w": 7, "1m": 31, all: null };
export const parseHistoryRange = (v: string | null): HistoryRange | null =>
  v === null || v === "" ? "all" : (HISTORY_RANGES as readonly string[]).includes(v.toLowerCase()) ? (v.toLowerCase() as HistoryRange) : null;

type Row = Record<string, any>;
const f = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? 0 : Number(v));
const r2 = (v: number) => Math.round(v * 100) / 100;

export const toPoint = (r: Row) => ({
  id: r.id === undefined || r.id === null ? null : Number(r.id), recorded_at: r.recorded_at ? new Date(r.recorded_at).toISOString() : null,
  total_equity: f(r.total_equity), cash: f(r.cash), buying_power: f(r.buying_power), day_pnl: f(r.day_pnl), total_pnl: f(r.total_pnl),
});

export function summarize(range: HistoryRange, points: ReturnType<typeof toPoint>[], account_mask: string | null) {
  const start = points.length ? points[0].total_equity : null;
  const end = points.length ? points[points.length - 1].total_equity : null;
  const usd = start !== null && end !== null ? r2(end - start) : 0;
  return {
    range, account_mask, start_equity: start, end_equity: end, total_return_usd: usd,
    total_return_pct: start ? r2((usd / start) * 100) : 0, milestones: MILESTONES, points,
  };
}

/** Appends one equity snapshot (called on every POST /api/portfolio with account fields). */
export async function appendHistory(a: Row) {
  const dayPnl = r2(f(a.day_realized_pnl) + f(a.day_unrealized_pnl));
  await sql()`
    INSERT INTO portfolio_history (recorded_at, account_mask, total_equity, cash, buying_power, day_pnl, total_pnl)
    VALUES (COALESCE(${a.updated_at ?? null}::timestamptz, now()), ${a.account_mask}, ${a.total_equity}, ${a.cash}, ${a.buying_power},
      ${dayPnl}, ${a.total_pnl ?? 0})`;
}

const MAX_CHART_POINTS = 5000;

/** Evenly downsamples a sorted series to at most `max` points while always preserving first and last points. */
export function downsamplePoints<T>(points: T[], max = MAX_CHART_POINTS): T[] {
  if (points.length <= max || max < 2) return points;
  const out: T[] = [points[0]];
  const step = (points.length - 1) / (max - 1);
  for (let i = 1; i < max - 1; i++) out.push(points[Math.round(i * step)]);
  out.push(points[points.length - 1]);
  return out;
}

/** Loads the curve strictly read-only (never inserts on GET), partitioned by active account_mask, with full-window endpoints. */
export async function loadHistory(range: HistoryRange, now = new Date()) {
  const db = sql();
  const days = DAYS[range];
  // "1D" is the latest trading session, not the last 24 hours, so weekends still show Friday.
  const since = days === null ? null : new Date(range === "1d" ? etInstant(latestSession(now), 0) : now.getTime() - days * 86400_000).toISOString();
  const query = () => (since === null
    ? db`SELECT * FROM portfolio_history ORDER BY recorded_at ASC, id ASC`
    : db`SELECT * FROM portfolio_history WHERE recorded_at >= ${since} ORDER BY recorded_at ASC, id ASC`);
  let rows2 = (((await query()) ?? []) as Row[]).filter((x) => x && x.total_equity !== undefined);
  // Partition by the active account_mask (latest snapshot or latest history row) so different accounts never combine into one return.
  const activeMask = rows2.length ? (String(rows2[rows2.length - 1].account_mask ?? "") || null) : null;
  if (activeMask) rows2 = rows2.filter((r) => !r.account_mask || String(r.account_mask) === activeMask);
  let staleFallback = false;
  if (!rows2.length) {
    const live = ((await db`SELECT * FROM portfolio_snapshots ORDER BY updated_at DESC, id DESC LIMIT 1`) ?? []) as Row[];
    const rawAcct = live.find((x) => x && x.total_equity !== undefined);
    if (rawAcct) {
      const scoped = scopeAccountToTradingDay(toAccount(rawAcct), now);
      const sourceAt = rawAcct.updated_at ? new Date(rawAcct.updated_at).toISOString() : null;
      staleFallback = Boolean(since && (!sourceAt || Date.parse(sourceAt) < Date.parse(since)));
      rows2 = [{ id: null, recorded_at: sourceAt, account_mask: scoped.account_mask, total_equity: scoped.total_equity,
        cash: scoped.cash, buying_power: scoped.buying_power, day_pnl: r2(f(scoped.day_realized_pnl) + f(scoped.day_unrealized_pnl)), total_pnl: 0 }];
    }
  }
  const mask = rows2.length ? String(rows2[rows2.length - 1].account_mask ?? "") || null : null;
  if (range === "1d" && since !== null && rows2.length && !staleFallback) {
    const prior = (mask
      ? await db`SELECT * FROM portfolio_history WHERE recorded_at < ${since} AND account_mask = ${mask} ORDER BY recorded_at DESC, id DESC LIMIT 1`
      : await db`SELECT * FROM portfolio_history WHERE recorded_at < ${since} ORDER BY recorded_at DESC, id DESC LIMIT 1`) as Row[];
    const base = (prior ?? []).find((x) => x && x.total_equity !== undefined && x.id !== rows2[0].id);
    if (base) rows2 = [base, ...rows2];
  }
  const fullPoints = rows2.map(toPoint);
  const base = summarize(range, fullPoints, mask);
  let flows: Cashflow[] | null = null;
  try { flows = await loadCashflows(); } catch { flows = null; }
  if (flows === null) {
    return { ...base, points: downsamplePoints(base.points), cashflows: [], cashflows_available: false, cashflow_summary: null, ...(staleFallback ? { stale_fallback: true } : {}) };
  }
  const enriched = withCashflows(base, flows);
  return { ...enriched, points: downsamplePoints(enriched.points), cashflows_available: true, ...(staleFallback ? { stale_fallback: true } : {}) };
}

/** Round 9 additive enrichment: preserves every existing field. */
export function withCashflows<T extends ReturnType<typeof summarize>>(base: T, flows: Cashflow[]) {
  const t0 = base.points.length ? Date.parse(base.points[0].recorded_at ?? "") : NaN;
  const inRange = flows.filter((c) => !Number.isFinite(t0) || Date.parse(c.occurred_at) >= t0);
  return { ...base, points: annotatePoints(base.points, flows), cashflows: inRange, cashflow_summary: cashflowPerformance(base.points, flows) };
}
