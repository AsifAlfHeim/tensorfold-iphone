import { sql } from "./db";
import { annotatePoints, cashflowPerformance, loadCashflows, type Cashflow } from "./cashflows";
import { etInstant, latestSession } from "./marketCalendar";

export const HISTORY_RANGES = ["1d", "1w", "1m", "all"] as const;
export type HistoryRange = (typeof HISTORY_RANGES)[number];
export const MILESTONES = [
  { label: "$1,000 (10% risk tier)", value: 1000, risk_label: "10% risk" },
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

/** Loads the curve. Empty history + a live account row => seeds exactly ONE real point (no fabricated gains). */
export async function loadHistory(range: HistoryRange) {
  const db = sql();
  const days = DAYS[range];
  // "1D" is the latest trading session, not the last 24 hours, so weekends still show Friday.
  const since = days === null ? null : new Date(range === "1d" ? etInstant(latestSession(new Date()), 0) : Date.now() - days * 86400_000).toISOString();
  const query = () => (since === null
    ? db`SELECT * FROM portfolio_history ORDER BY recorded_at ASC, id ASC LIMIT 5000`
    : db`SELECT * FROM portfolio_history WHERE recorded_at >= ${since} ORDER BY recorded_at ASC, id ASC LIMIT 5000`);
  let rows2 = (((await query()) ?? []) as Row[]).filter((x) => x && x.total_equity !== undefined);
  if (!rows2.length) {
    const any = ((await db`SELECT id FROM portfolio_history LIMIT 1`) ?? []) as Row[];
    const empty = !any.filter((x) => x && x.id !== undefined).length;
    const live = ((await db`SELECT * FROM portfolio_snapshots ORDER BY updated_at DESC, id DESC LIMIT 1`) ?? []) as Row[];
    const acct = live.find((x) => x && x.total_equity !== undefined);
    if (acct) {
      if (empty) await appendHistory({ ...acct, updated_at: null, total_pnl: 0 });
      // Within a short range with stale history, show the latest real equity as a flat point.
      rows2 = [{ id: null, recorded_at: new Date().toISOString(), account_mask: acct.account_mask, total_equity: acct.total_equity,
        cash: acct.cash, buying_power: acct.buying_power, day_pnl: f(acct.day_realized_pnl) + f(acct.day_unrealized_pnl), total_pnl: 0 }];
    }
  }
  if (range === "1d" && since !== null && rows2.length) {
    const prior = ((await db`SELECT * FROM portfolio_history WHERE recorded_at < ${since} ORDER BY recorded_at DESC, id DESC LIMIT 1`) ?? []) as Row[];
    const base = prior.find((x) => x && x.total_equity !== undefined && x.id !== rows2[0].id);
    if (base) rows2 = [base, ...rows2];
  }
  const rows = rows2;
  const mask = rows.length ? String(rows[rows.length - 1].account_mask ?? "") || null : null;
  const base = summarize(range, rows.map(toPoint), mask);
  return withCashflows(base, await loadCashflows().catch(() => [] as Cashflow[]));
}

/** Round 9 additive enrichment: preserves every existing field. */
export function withCashflows<T extends ReturnType<typeof summarize>>(base: T, flows: Cashflow[]) {
  const t0 = base.points.length ? Date.parse(base.points[0].recorded_at ?? "") : NaN;
  const inRange = flows.filter((c) => !Number.isFinite(t0) || Date.parse(c.occurred_at) >= t0);
  return { ...base, points: annotatePoints(base.points, flows), cashflows: inRange, cashflow_summary: cashflowPerformance(base.points, flows) };
}
