import { sql } from "./db";
import { todayEt } from "./http";
import { parseThought } from "./portfolioData";

type Row = Record<string, any>;
export const MONTH_RE = /^\d{4}-(0[1-9]|1[0-2])$/;
export const currentMonthEt = (now = new Date()) => todayEt(now).slice(0, 7);
const r2 = (v: number) => Math.round(v * 100) / 100;
const numOr = (v: unknown) => (v === null || v === undefined || v === "" ? null : Number.isFinite(Number(v)) ? Number(v) : null);
const etDate = (v: unknown): string | null => {
  if (!v) return null;
  const d = new Date(v as string);
  return Number.isFinite(d.getTime()) ? todayEt(d) : null;
};
const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };

export type CalendarDay = {
  date: string; realized_pnl: number; realized_pnl_pct: number | null; start_equity: number | null; trade_count: number; wins: number; losses: number;
  decisions_count: number; has_post_close_brief: boolean; trades: Row[]; decisions: Row[]; post_close_brief: Row | null;
  /** Positions entered this day but closed on a later one (their P&L counts on the close date). */
  opened_trades: Row[];
};

/** Pure aggregation over real rows (no synthesized trades). Only closed trades with pnl count toward realized P&L.
 *  Returns are measured against equity before each session: pass portfolio_history rows, or one number to use for every day.
 *  Percentages are null when that equity is unknown. */
export function buildPortfolioCalendar(month: string, trades: Row[], decisions: Row[], briefs: Row[], equity: number | null | Row[]) {
  const history = Array.isArray(equity) ? equity.map((h) => ({ at: iso(h.recorded_at), date: etDate(h.recorded_at), eq: numOr(h.total_equity), pnl: numOr(h.day_pnl) ?? 0 }))
    .filter((h) => h.at && h.date && h.eq !== null && h.eq > 0).sort((a, b) => String(a.at).localeCompare(String(b.at))) : null;
  const equityBefore = (date: string): number | null => {
    if (!history) return typeof equity === "number" && equity > 0 ? equity : null;
    const prior = history.filter((h) => String(h.date) < date).at(-1);
    if (prior) return prior.eq;
    const same = history.find((h) => h.date === date); // first day on record: back out that day's P&L
    return same && same.eq !== null && same.eq - same.pnl > 0 ? r2(same.eq - same.pnl) : null;
  };
  const pctOf = (pnl: number, base: number | null) => (base ? r2((pnl / base) * 100) : null);
  const days = new Map<string, CalendarDay>();
  const day = (date: string) => {
    let d = days.get(date);
    if (!d) { d = { date, realized_pnl: 0, realized_pnl_pct: null, start_equity: null, trade_count: 0, wins: 0, losses: 0, decisions_count: 0, has_post_close_brief: false, trades: [], decisions: [], post_close_brief: null, opened_trades: [] }; days.set(date, d); }
    return d;
  };
  for (const t of trades) {
    const date = etDate(t.closed_at ?? t.opened_at), opened = etDate(t.opened_at);
    const pnl = numOr(t.pnl);
    const row = { ...t, qty: numOr(t.qty), entry_price: numOr(t.entry_price), exit_price: numOr(t.exit_price), pnl,
      opened_at: iso(t.opened_at), closed_at: iso(t.closed_at), updated_at: iso(t.updated_at), thought_process: parseThought(t.thought_process) };
    if (opened && opened !== date && opened.startsWith(month)) day(opened).opened_trades.push(row);
    if (!date || !date.startsWith(month)) continue;
    const d = day(date);
    d.trades.push(row); d.trade_count++;
    if (t.closed_at && pnl !== null) {
      d.realized_pnl += pnl;
      if (pnl > 0) d.wins++; else if (pnl < 0) d.losses++;
    }
  }
  for (const x of decisions) {
    const date = etDate(x.timestamp ?? x.created_at);
    if (!date || !date.startsWith(month)) continue;
    const d = day(date);
    d.decisions.push({ ...x, timestamp: iso(x.timestamp), created_at: iso(x.created_at) }); d.decisions_count++;
  }
  for (const b of briefs) {
    const date = b.brief_date instanceof Date ? b.brief_date.toISOString().slice(0, 10) : b.brief_date ? String(b.brief_date).slice(0, 10) : null;
    if (!date || !date.startsWith(month)) continue;
    const d = day(date);
    d.post_close_brief = { ...b, brief_date: date, created_at: iso(b.created_at), updated_at: iso(b.updated_at) }; d.has_post_close_brief = true;
  }
  const list = [...days.values()].sort((a, b) => a.date.localeCompare(b.date));
  for (const d of list) { d.realized_pnl = r2(d.realized_pnl); d.start_equity = equityBefore(d.date); d.realized_pnl_pct = pctOf(d.realized_pnl, d.start_equity); }
  const traded = list.filter((d) => d.trade_count > 0);
  const net = r2(list.reduce((s, d) => s + d.realized_pnl, 0));
  const wins = list.reduce((s, d) => s + d.wins, 0), losses = list.reduce((s, d) => s + d.losses, 0);
  return {
    month,
    summary: {
      net_pnl: net, net_pnl_pct: pctOf(net, equityBefore(traded[0]?.date ?? `${month}-01`)), trading_days: traded.length,
      green_days: traded.filter((d) => d.realized_pnl > 0).length, red_days: traded.filter((d) => d.realized_pnl < 0).length,
      flat_days: traded.filter((d) => d.realized_pnl === 0).length, total_trades: traded.reduce((s, d) => s + d.trade_count, 0),
      wins, losses, win_rate: wins + losses ? r2((wins / (wins + losses)) * 100) : null,
    },
    days: list,
  };
}

/** Month bounds widened by a day each side; exact ET-date filtering happens in buildPortfolioCalendar. */
export function monthBounds(month: string) {
  const [y, m] = month.split("-").map(Number);
  return { from: new Date(Date.UTC(y, m - 1, 1) - 86400000).toISOString(), to: new Date(Date.UTC(y, m, 1) + 86400000).toISOString() };
}

export async function loadPortfolioCalendar(month: string) {
  const db = sql();
  const { from, to } = monthBounds(month);
  const unavailable: string[] = [];
  const safe = (name: string, p: Promise<unknown>) => p.then((r) => (r ?? []) as Row[]).catch((e) => {
    console.error("[calendar]", name, e instanceof Error ? e.message : "query failed");
    unavailable.push(name);
    return [] as Row[];
  });
  const [trades, decisions, briefs, history] = await Promise.all([
    // Trades are the calendar: let a failure surface instead of rendering a month with no trades.
    db`SELECT * FROM portfolio_trades WHERE (COALESCE(closed_at, opened_at) >= ${from}::timestamptz AND COALESCE(closed_at, opened_at) < ${to}::timestamptz)
      OR (opened_at >= ${from}::timestamptz AND opened_at < ${to}::timestamptz) ORDER BY COALESCE(closed_at, opened_at)`.then((r) => (r ?? []) as Row[]),
    safe("decisions", db`SELECT * FROM trade_decisions WHERE timestamp >= ${from}::timestamptz AND timestamp < ${to}::timestamptz ORDER BY timestamp`),
    safe("briefs", db`SELECT *, brief_date::text AS brief_date FROM daily_briefs WHERE type = 'post_close' AND to_char(brief_date, 'YYYY-MM') = ${month} ORDER BY brief_date`),
    safe("equity", db`SELECT recorded_at, total_equity, day_pnl FROM portfolio_history WHERE recorded_at < ${to}::timestamptz ORDER BY recorded_at DESC LIMIT 5000`),
  ]);
  return { ...buildPortfolioCalendar(month, trades, decisions, briefs, history), ...(unavailable.length ? { unavailable } : {}) };
}
