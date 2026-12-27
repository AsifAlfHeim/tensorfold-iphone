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
  date: string; realized_pnl: number; realized_pnl_pct: number; trade_count: number; wins: number; losses: number;
  decisions_count: number; has_post_close_brief: boolean; trades: Row[]; decisions: Row[]; post_close_brief: Row | null;
};

/** Pure aggregation over real rows (no synthesized trades). Only closed trades with pnl count toward realized P&L. */
export function buildPortfolioCalendar(month: string, trades: Row[], decisions: Row[], briefs: Row[], equity: number | null) {
  const base = equity && Number.isFinite(equity) && equity !== 0 ? Math.abs(equity) : 100;
  const days = new Map<string, CalendarDay>();
  const day = (date: string) => {
    let d = days.get(date);
    if (!d) { d = { date, realized_pnl: 0, realized_pnl_pct: 0, trade_count: 0, wins: 0, losses: 0, decisions_count: 0, has_post_close_brief: false, trades: [], decisions: [], post_close_brief: null }; days.set(date, d); }
    return d;
  };
  for (const t of trades) {
    const date = etDate(t.closed_at ?? t.opened_at);
    if (!date || !date.startsWith(month)) continue;
    const pnl = numOr(t.pnl);
    const row = { ...t, qty: numOr(t.qty), entry_price: numOr(t.entry_price), exit_price: numOr(t.exit_price), pnl,
      opened_at: iso(t.opened_at), closed_at: iso(t.closed_at), updated_at: iso(t.updated_at), thought_process: parseThought(t.thought_process) };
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
    const date = b.brief_date ? String(b.brief_date).slice(0, 10) : null;
    if (!date || !date.startsWith(month)) continue;
    const d = day(date);
    d.post_close_brief = { ...b, brief_date: date, created_at: iso(b.created_at), updated_at: iso(b.updated_at) }; d.has_post_close_brief = true;
  }
  const list = [...days.values()].sort((a, b) => a.date.localeCompare(b.date));
  for (const d of list) { d.realized_pnl = r2(d.realized_pnl); d.realized_pnl_pct = r2((d.realized_pnl / base) * 100); }
  const traded = list.filter((d) => d.trade_count > 0);
  const net = r2(list.reduce((s, d) => s + d.realized_pnl, 0));
  const wins = list.reduce((s, d) => s + d.wins, 0), losses = list.reduce((s, d) => s + d.losses, 0);
  return {
    month,
    summary: {
      net_pnl: net, net_pnl_pct: r2((net / base) * 100), trading_days: traded.length,
      green_days: traded.filter((d) => d.realized_pnl > 0).length, red_days: traded.filter((d) => d.realized_pnl < 0).length,
      flat_days: traded.filter((d) => d.realized_pnl === 0).length, total_trades: traded.reduce((s, d) => s + d.trade_count, 0),
      wins, losses, win_rate: wins + losses ? r2((wins / (wins + losses)) * 100) : 0,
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
  const safe = (p: Promise<unknown>) => p.then((r) => (r ?? []) as Row[]).catch(() => [] as Row[]);
  const [trades, decisions, briefs, snaps] = await Promise.all([
    safe(db`SELECT * FROM portfolio_trades WHERE COALESCE(closed_at, opened_at) >= ${from}::timestamptz AND COALESCE(closed_at, opened_at) < ${to}::timestamptz ORDER BY COALESCE(closed_at, opened_at)`),
    safe(db`SELECT * FROM trade_decisions WHERE timestamp >= ${from}::timestamptz AND timestamp < ${to}::timestamptz ORDER BY timestamp`),
    safe(db`SELECT * FROM daily_briefs WHERE type = 'post_close' AND to_char(brief_date, 'YYYY-MM') = ${month} ORDER BY brief_date`),
    safe(db`SELECT total_equity FROM portfolio_snapshots ORDER BY updated_at DESC, id DESC LIMIT 1`),
  ]);
  return buildPortfolioCalendar(month, trades, decisions, briefs, numOr(snaps[0]?.total_equity));
}
