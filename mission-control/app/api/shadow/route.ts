import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { bad, guardRead, isObj, num, readIngest, str } from "@/lib/http";
import { ensureShadowClean } from "@/lib/migrate";
import { isVixStrategy, isVixSymbol, leaderboardQuery } from "@/lib/queries";

export const dynamic = "force-dynamic";

/** Body: { strategy: {id,name,...} } and/or { trade: {strategy_id,symbol,side,entry_price,exit_price?} } */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const db = sql();
  const { strategy, trade } = r.body as { strategy?: Record<string, unknown>; trade?: Record<string, unknown> };
  if (!strategy && !trade) return bad("strategy or trade required");
  if (strategy !== undefined && (!isObj(strategy) || !str(strategy.id) || !str(strategy.name)))
    return bad("strategy.id and strategy.name required");
  if (trade !== undefined && (!isObj(trade) || !str(trade.strategy_id) || !str(trade.symbol) ||
      (str(trade.side) !== "long" && str(trade.side) !== "short") || num(trade.entry_price) === null))
    return bad("trade needs strategy_id, symbol, side, entry_price");
  if ((strategy && (isVixStrategy(strategy.id) || isVixSymbol(isObj(strategy.params) ? strategy.params.symbol : null))) ||
      (trade && (isVixStrategy(trade.strategy_id) || isVixSymbol(trade.symbol))))
    return bad("shadow strategies run on SPY and QQQ only; VIX is rejected");
  // Both halves are validated above, so a bad trade can no longer leave a half-written strategy behind.
  if (strategy) {
    const id = str(strategy.id), name = str(strategy.name);
    await db`INSERT INTO shadow_strategies (id, name, description, parked, params)
      VALUES (${id}, ${name}, ${str(strategy.description)}, ${strategy.parked !== false}, ${JSON.stringify(strategy.params ?? {})}::jsonb)
      ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, description = EXCLUDED.description,
        parked = EXCLUDED.parked, params = EXCLUDED.params`;
  }
  if (trade) {
    const sid = str(trade.strategy_id), symbol = str(trade.symbol)?.toUpperCase(), side = str(trade.side);
    const entry = num(trade.entry_price), exit = num(trade.exit_price), qty = num(trade.qty) ?? 1;
    if (!sid || !symbol || (side !== "long" && side !== "short") || entry === null)
      return bad("trade needs strategy_id, symbol, side, entry_price");
    const pnl = exit === null ? null : (side === "long" ? exit - entry : entry - exit) * qty;
    await db`INSERT INTO shadow_trades (strategy_id, symbol, side, qty, entry_price, exit_price, pnl, r_multiple, closed_at)
      VALUES (${sid}, ${symbol}, ${side}, ${qty}, ${entry}, ${exit}, ${pnl}, ${num(trade.r_multiple)},
        ${exit === null ? null : new Date().toISOString()})`;
  }
  return NextResponse.json({ ok: true });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureShadowClean();
  const rows = (await leaderboardQuery()) as Record<string, unknown>[];
  return NextResponse.json({ leaderboard: rows.filter((r) => !isVixStrategy(r.id)) });
}
