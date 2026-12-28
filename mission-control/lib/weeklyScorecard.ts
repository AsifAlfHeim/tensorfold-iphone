import { sql } from "./db";
import { addDays, etClock } from "./marketCalendar";
import { cashflowPerformance, toCashflow } from "./cashflows";

type Row = Record<string, any>;
const r2 = (v: number) => Math.round(v * 100) / 100;
const n = (v: unknown) => (v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
export type StrategyLine = { name: string; pnl_usd: number; win_rate_pct: number; trades: number };

/** Monday (ET calendar) of the week containing `date` (YYYY-MM-DD). */
export function weekStartOf(date: string): string {
  const d = new Date(`${date}T00:00:00Z`).getUTCDay();
  return addDays(date, d === 0 ? -6 : 1 - d);
}
export const isWeekParam = (v: string | null): v is string => !!v && /^\d{4}-\d{2}-\d{2}$/.test(v) && Number.isFinite(Date.parse(`${v}T00:00:00Z`));
/** Default = the most recently completed-or-current week; on Sunday night that's the week ending today. */
export const defaultWeek = (now = new Date()) => weekStartOf(etClock(now).date);
export const weekLabel = (start: string) => {
  const f = (d: string) => new Date(`${d}T12:00:00Z`).toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
  return `Week of ${f(start)} – ${f(addDays(start, 6))}`;
};

export function strategyLines(trades: Row[]): StrategyLine[] {
  const m = new Map<string, { pnl: number; wins: number; n: number }>();
  for (const t of trades) {
    const p = n(t.pnl); if (p == null) continue;
    const k = String(t.strategy ?? "").trim() || "Unlabeled"; const s = m.get(k) ?? { pnl: 0, wins: 0, n: 0 };
    s.pnl += p; s.n++; if (t.outcome === "win" || (t.outcome == null && p > 0)) s.wins++; m.set(k, s);
  }
  return [...m].map(([name, s]) => ({ name, pnl_usd: r2(s.pnl), win_rate_pct: r2((s.wins / s.n) * 100), trades: s.n })).sort((a, b) => b.pnl_usd - a.pnl_usd);
}

export function buildWeeklyScorecard(i: { week_start: string; history: Row[]; cashflows: Row[]; trades: Row[]; shadow: Row[]; usage: Row[]; available_weeks?: string[]; summary_note?: string | null; now?: Date }) {
  const pts = i.history.filter((p) => n(p.total_equity) != null).map((p) => ({ recorded_at: new Date(p.recorded_at).toISOString(), total_equity: Number(p.total_equity) }))
    .sort((a, b) => Date.parse(a.recorded_at) - Date.parse(b.recorded_at));
  const flows = i.cashflows.map(toCashflow);
  const perf = cashflowPerformance(pts, flows);
  const closed = i.trades.filter((t) => n(t.pnl) != null && t.outcome !== "open");
  const wins = closed.filter((t) => t.outcome === "win" || (t.outcome == null && Number(t.pnl) > 0)).length;
  const losses = closed.filter((t) => t.outcome === "loss" || (t.outcome == null && Number(t.pnl) < 0)).length;
  const lines = strategyLines(closed);
  const livePnl = r2(closed.reduce((a, t) => a + Number(t.pnl), 0));
  const shadowPnl = r2(i.shadow.reduce((a, t) => a + (n(t.pnl) ?? 0), 0));
  const prov = new Map<string, number>();
  for (const u of i.usage) { const k = String(u.provider ?? u.account_id ?? "unknown"); prov.set(k, (prov.get(k) ?? 0) + (n(u.spend_usd) ?? 0)); }
  const by_provider = [...prov].map(([provider, s]) => ({ provider, spend_usd: r2(s) })).sort((a, b) => b.spend_usd - a.spend_usd);
  // Prefer the equity curve; without history, fall back to realized trade P&L (honest: no fabricated equity).
  const tradingPnl = pts.length >= 2 ? perf.trading_pnl_usd : livePnl;
  const startEq = pts.length ? pts[0].total_equity : null, endEq = pts.length ? pts[pts.length - 1].total_equity : null;
  const auto = closed.length
    ? `${closed.length} trade${closed.length === 1 ? "" : "s"}, ${wins}W/${losses}L. Trading P&L ${tradingPnl >= 0 ? "+" : "-"}$${Math.abs(tradingPnl).toFixed(2)}${lines[0] ? `; best ${lines[0].name}` : ""}.`
    : "No closed trades this week.";
  return {
    week_start: i.week_start, week_end: addDays(i.week_start, 6), label: weekLabel(i.week_start), generated_at: (i.now ?? new Date()).toISOString(),
    available_weeks: [...new Set([...(i.available_weeks ?? []), i.week_start])].sort().reverse(),
    trading_pnl_usd: tradingPnl, trading_return_pct: pts.length >= 2 ? perf.trading_return_pct : startEq ? r2((tradingPnl / startEq) * 100) : 0,
    net_cashflow_usd: r2(flows.reduce((a, c) => a + (c.flow_type === "withdrawal" ? -c.amount : c.amount), 0)),
    start_equity_usd: startEq, end_equity_usd: endEq, trade_count: closed.length, win_count: wins, loss_count: losses,
    win_rate_pct: closed.length ? r2((wins / closed.length) * 100) : 0,
    best_strategy: lines[0] ?? null, worst_strategy: lines.length > 1 ? lines[lines.length - 1] : null,
    live_vs_shadow: { live_pnl_usd: livePnl, shadow_pnl_usd: shadowPnl, delta_usd: r2(livePnl - shadowPnl) },
    ai_spend: { total_usd: r2(by_provider.reduce((a, p) => a + p.spend_usd, 0)), by_provider },
    summary_note: i.summary_note?.trim() || auto,
  };
}
export type WeeklyScorecard = ReturnType<typeof buildWeeklyScorecard>;

export async function loadWeeklyScorecard(week_start: string) {
  const db = sql();
  const safe = (p: Promise<unknown>) => p.then((r) => (Array.isArray(r) ? (r as Row[]) : [])).catch(() => [] as Row[]);
  const end = addDays(week_start, 7);
  const [history, prior, cashflows, trades, shadow, usage, weeks, stored] = await Promise.all([
    safe(db`SELECT recorded_at, total_equity FROM portfolio_history WHERE recorded_at >= ${week_start}::date AND recorded_at < ${end}::date ORDER BY recorded_at ASC LIMIT 5000`),
    safe(db`SELECT recorded_at, total_equity FROM portfolio_history WHERE recorded_at < ${week_start}::date ORDER BY recorded_at DESC LIMIT 1`),
    safe(db`SELECT id, occurred_at, amount, flow_type, note, created_at FROM portfolio_cashflows WHERE occurred_at >= ${week_start}::date AND occurred_at < ${end}::date`),
    safe(db`SELECT id, strategy, pnl, outcome, closed_at FROM portfolio_trades WHERE closed_at >= ${week_start}::date AND closed_at < ${end}::date`),
    safe(db`SELECT id, pnl, closed_at FROM shadow_trades WHERE closed_at >= ${week_start}::date AND closed_at < ${end}::date`),
    safe(db`SELECT u.account_id, COALESCE(a.provider, u.account_id) AS provider, u.spend_usd FROM ai_fleet_daily_usage u LEFT JOIN ai_fleet_accounts a ON a.account_id = u.account_id WHERE u.usage_date >= ${week_start}::date AND u.usage_date < ${end}::date`),
    safe(db`SELECT DISTINCT to_char(date_trunc('week', closed_at AT TIME ZONE 'America/New_York'), 'YYYY-MM-DD') AS w FROM portfolio_trades WHERE closed_at IS NOT NULL ORDER BY w DESC LIMIT 52`),
    safe(db`SELECT week_start, summary_note FROM weekly_scorecards WHERE week_start = ${week_start}::date LIMIT 1`),
  ]);
  return buildWeeklyScorecard({ week_start, history: [...prior, ...history], cashflows, trades, shadow, usage,
    available_weeks: weeks.map((w) => String(w.w)).filter(isWeekParam), summary_note: stored[0]?.summary_note ?? null });
}

export async function saveWeeklyScorecard(card: WeeklyScorecard, note: string | null) {
  await sql()`INSERT INTO weekly_scorecards (week_start, payload, summary_note, generated_at, updated_at)
    VALUES (${card.week_start}::date, ${JSON.stringify(card)}::jsonb, ${note ?? card.summary_note}, now(), now())
    ON CONFLICT (week_start) DO UPDATE SET payload = EXCLUDED.payload, summary_note = EXCLUDED.summary_note, generated_at = now(), updated_at = now()`;
}
