import { NextResponse } from "next/server";
import { aggregateAnalyticsBreakdown } from "@/lib/analyticsBreakdown";
import { sql } from "@/lib/db";
import { guardRead } from "@/lib/http";
import { ensureBriefsSchema, ensureDecisionsSchema, ensurePortfolioSchema } from "@/lib/migrate";

export const dynamic = "force-dynamic";
type O = Record<string, unknown>;

/** Win/loss by ET time-of-day and day type over real closed portfolio_trades. */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await Promise.all([ensurePortfolioSchema(), ensureBriefsSchema(), ensureDecisionsSchema()]);
  const db = sql();
  const safe = async (p: Promise<unknown>) => { try { return ((await p) as O[]) ?? []; } catch { return []; } };
  const [trades, briefs, decisions] = await Promise.all([
    safe(db`SELECT id, symbol, strategy, day_type, pnl, outcome, opened_at, closed_at FROM portfolio_trades
      WHERE COALESCE(outcome, '') <> 'open' AND (closed_at IS NOT NULL OR outcome IN ('win','loss','breakeven'))
      ORDER BY COALESCE(closed_at, opened_at) DESC LIMIT 5000`),
    safe(db`SELECT brief_date::text AS brief_date, type, regime, metrics FROM daily_briefs ORDER BY brief_date DESC LIMIT 1000`),
    safe(db`SELECT trade_id, day_type FROM trade_decisions WHERE trade_id IS NOT NULL AND day_type IS NOT NULL ORDER BY timestamp DESC LIMIT 5000`),
  ]);
  return NextResponse.json(aggregateAnalyticsBreakdown(trades, briefs, decisions));
}
