import { randomUUID } from "node:crypto";
import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { bad, guardRead, isObj, num, readIngest, str, ts } from "@/lib/http";
import { ensureDecisionsSchema, ensurePortfolioHistorySchema, ensurePortfolioSchema } from "@/lib/migrate";
import { parseDecisions, parseThoughtProcess, upsertDecisions } from "@/lib/decisions";
import { appendHistory } from "@/lib/portfolioHistory";
import { loadPortfolio } from "@/lib/portfolioData";
import { normalizeOpenPosition } from "@/lib/options";
import { inferAssetClass, safeRecord, type RecordInput } from "@/lib/tickerHistory";

export const dynamic = "force-dynamic";

const ACCOUNT_KEYS = ["account_mask", "total_equity", "cash", "buying_power", "day_realized_pnl", "day_unrealized_pnl",
  "open_positions_count", "daily_trades_count", "daily_trades_limit", "max_risk_per_trade_pct", "daily_loss_cap_pct", "updated_at"];
const OUTCOMES = new Set(["win", "loss", "breakeven", "open"]);
const RISK_KEYS = ["day_realized_pnl", "day_unrealized_pnl", "daily_trades_count"];
type O = Record<string, unknown>;

function parseAccount(a: O): O | string {
  const mask = str(a.account_mask);
  if (!mask) return "account.account_mask required";
  const out: O = { account_mask: mask };
  for (const k of ["total_equity", "cash", "buying_power"]) {
    const v = num(a[k]);
    if (v === null) return `account.${k} must be a number`;
    out[k] = v;
  }
  const opt: [string, number][] = [["day_realized_pnl", 0], ["day_unrealized_pnl", 0], ["open_positions_count", 0],
    ["daily_trades_count", 0], ["daily_trades_limit", 2], ["max_risk_per_trade_pct", 25], ["daily_loss_cap_pct", 24]];
  const missing: string[] = [];
  for (const [k, d] of opt) {
    if (a[k] === undefined || a[k] === null) { out[k] = d; if (RISK_KEYS.includes(k)) missing.push(k); continue; }
    const v = num(a[k]);
    if (v === null) return `account.${k} must be a number`;
    if (k.endsWith("_pct") && (v < 0 || v > 100)) return `account.${k} must be 0..100`;
    out[k] = v;
  }
  out.updated_at = ts(a.updated_at);
  if (a.total_pnl !== undefined && a.total_pnl !== null) {
    const v = num(a.total_pnl);
    if (v === null) return "account.total_pnl must be a number";
    out.total_pnl = v;
  }
  // The columns are NOT NULL, so record which risk inputs were defaulted; readers must not present those zeros as fact.
  out.meta = { ...(isObj(a.meta) ? a.meta : {}), ...(missing.length ? { missing_risk_fields: missing } : {}) };
  if (a.open_positions !== undefined && a.open_positions !== null) {
    if (!Array.isArray(a.open_positions)) return "open_positions must be an array";
    const ops = a.open_positions.map((p, i) => normalizeOpenPosition(p, i));
    const err = ops.find((p) => typeof p === "string");
    if (err) return err as string;
    // Preserved verbatim (plus normalized option fields) in snapshot meta; surfaced by GET as open_positions.
    out.meta = { ...(out.meta as O), open_positions: ops };
    out.open_positions = ops;
  }
  return out;
}

function parseTrade(t: unknown, i: number): O | string {
  if (!isObj(t)) return `trades[${i}] must be an object`;
  const symbol = str(t.symbol)?.toUpperCase();
  if (!symbol) return `trades[${i}].symbol required`;
  const out: O = { id: str(t.id) ?? randomUUID(), symbol, strategy: str(t.strategy), day_type: str(t.day_type),
    side: str(t.side), notes: str(t.notes), opened_at: ts(t.opened_at), closed_at: ts(t.closed_at) };
  for (const k of ["qty", "entry_price", "exit_price", "pnl"]) {
    if (t[k] === undefined || t[k] === null || t[k] === "") { out[k] = null; continue; }
    const v = num(t[k]);
    if (v === null) return `trades[${i}].${k} must be a number`;
    out[k] = v;
  }
  const outcome = str(t.outcome)?.toLowerCase() ?? null;
  if (outcome && !OUTCOMES.has(outcome)) return `trades[${i}].outcome must be win|loss|breakeven|open`;
  out.outcome = outcome;
  out.thought_process = parseThoughtProcess(t);
  return out;
}

function parseStrategy(s: unknown, i: number): O | string {
  if (!isObj(s)) return `strategies[${i}] must be an object`;
  const name = str(s.name);
  if (!name) return `strategies[${i}].name required`;
  const rating = s.rating === undefined || s.rating === null ? null : num(s.rating);
  if (rating !== null && (!Number.isInteger(rating) || rating < 1 || rating > 5)) return `strategies[${i}].rating must be 1-5`;
  if (s.rating !== undefined && s.rating !== null && rating === null) return `strategies[${i}].rating must be 1-5`;
  const weight = s.weight_pct === undefined || s.weight_pct === null ? null : num(s.weight_pct);
  if (s.weight_pct !== undefined && s.weight_pct !== null && weight === null) return `strategies[${i}].weight_pct must be a number`;
  return { name, rating, weight_pct: weight, active: s.active !== false, notes: str(s.notes) };
}

/** Body: { account? | top-level account fields, trade? | trades?, strategies?, replace_strategies? } */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const baseAccount = isObj(b.account) ? b.account
    : ACCOUNT_KEYS.some((k) => b[k] !== undefined) ? (b as O) : undefined;
  // open_positions may sit at the top level or inside account.
  const rawAccount = baseAccount && b.open_positions !== undefined && baseAccount.open_positions === undefined
    ? { ...baseAccount, open_positions: b.open_positions } : baseAccount;
  if (b.open_positions !== undefined && !baseAccount) return bad("open_positions requires account fields");
  if (b.account !== undefined && !isObj(b.account)) return bad("account must be an object");
  const rawTrades = b.trades !== undefined ? b.trades : b.trade !== undefined ? [b.trade] : undefined;
  if (rawTrades !== undefined && !Array.isArray(rawTrades)) return bad("trades must be an array");
  if (b.strategies !== undefined && !Array.isArray(b.strategies)) return bad("strategies must be an array");
  if (b.decisions !== undefined && !Array.isArray(b.decisions)) return bad("decisions must be an array");
  if (!rawAccount && !rawTrades && !b.strategies && !b.decisions) return bad("account, trade(s), strategies or decisions required");

  // Validate everything before any write.
  const account = rawAccount ? parseAccount(rawAccount) : null;
  if (typeof account === "string") return bad(account);
  const trades = (rawTrades ?? []).map(parseTrade);
  const tErr = trades.find((t) => typeof t === "string");
  if (tErr) return bad(tErr as string);
  const strategies = ((b.strategies as unknown[]) ?? []).map(parseStrategy);
  const sErr = strategies.find((s) => typeof s === "string");
  if (sErr) return bad(sErr as string);
  const decisions = Array.isArray(b.decisions) ? parseDecisions(b.decisions) : [];
  if (typeof decisions === "string") return bad(decisions);

  await ensurePortfolioSchema();
  const db = sql();
  let snapshot_id: unknown = null;
  if (account) {
    const a = account;
    const rows = (await db`
      INSERT INTO portfolio_snapshots (account_mask, total_equity, cash, buying_power, day_realized_pnl, day_unrealized_pnl,
        open_positions_count, daily_trades_count, daily_trades_limit, max_risk_per_trade_pct, daily_loss_cap_pct, meta, updated_at)
      VALUES (${a.account_mask}, ${a.total_equity}, ${a.cash}, ${a.buying_power}, ${a.day_realized_pnl}, ${a.day_unrealized_pnl},
        ${a.open_positions_count}, ${a.daily_trades_count}, ${a.daily_trades_limit}, ${a.max_risk_per_trade_pct},
        ${a.daily_loss_cap_pct}, ${JSON.stringify(a.meta)}::jsonb, COALESCE(${a.updated_at}::timestamptz, now()))
      RETURNING id`) as { id: unknown }[];
    snapshot_id = rows?.[0]?.id ?? null;
    await ensurePortfolioHistorySchema();
    await appendHistory(a);
  }
  for (const t of trades as O[]) {
    await db`
      INSERT INTO portfolio_trades (id, symbol, strategy, day_type, side, qty, entry_price, exit_price, pnl, outcome, notes, opened_at, closed_at, updated_at, thought_process)
      VALUES (${t.id}, ${t.symbol}, ${t.strategy}, ${t.day_type}, ${t.side}, ${t.qty}, ${t.entry_price}, ${t.exit_price},
        ${t.pnl}, ${t.outcome}, ${t.notes}, ${t.opened_at}, ${t.closed_at}, now(),
        ${t.thought_process ? JSON.stringify(t.thought_process) : null}::jsonb)
      ON CONFLICT (id) DO UPDATE SET symbol = EXCLUDED.symbol, strategy = EXCLUDED.strategy, day_type = EXCLUDED.day_type,
        side = EXCLUDED.side, qty = EXCLUDED.qty, entry_price = EXCLUDED.entry_price, exit_price = EXCLUDED.exit_price,
        pnl = EXCLUDED.pnl, outcome = EXCLUDED.outcome, notes = EXCLUDED.notes, opened_at = EXCLUDED.opened_at,
        closed_at = EXCLUDED.closed_at, updated_at = now(),
        thought_process = COALESCE(EXCLUDED.thought_process, portfolio_trades.thought_process)`;
  }
  const names = (strategies as O[]).map((s) => s.name as string);
  if (b.replace_strategies === true && Array.isArray(b.strategies))
    await db`DELETE FROM portfolio_strategies WHERE NOT (name = ANY(${names}::text[]))`;
  for (const s of strategies as O[]) {
    await db`
      INSERT INTO portfolio_strategies (name, rating, weight_pct, active, notes, updated_at)
      VALUES (${s.name}, ${s.rating}, ${s.weight_pct}, ${s.active}, ${s.notes}, now())
      ON CONFLICT (name) DO UPDATE SET rating = EXCLUDED.rating, weight_pct = EXCLUDED.weight_pct,
        active = EXCLUDED.active, notes = EXCLUDED.notes, updated_at = now()`;
  }
  if (decisions.length) { await ensureDecisionsSchema(); await upsertDecisions(decisions); }
  const traded: RecordInput[] = [];
  for (const p of (account && Array.isArray(account.open_positions) ? account.open_positions : []) as O[]) {
    const legs = Array.isArray(p.legs) ? p.legs : [];
    const sym = String(p.underlying ?? p.symbol ?? "").toUpperCase();
    if (!sym) continue;
    traded.push({ symbol: sym, event_type: "traded", source: "portfolio", legs: legs as RecordInput["legs"],
      asset_class: inferAssetClass(String(p.symbol ?? sym), { legs, instrumentType: str(p.instrument_type) }),
      display_label: str(p.strategy_name) ? `${sym} ${p.strategy_name}` : legs.length ? null : sym, price: num(p.avg_entry ?? p.entry_price) });
  }
  for (const t of trades as O[]) traded.push({ symbol: String(t.symbol), event_type: "traded", source: "portfolio",
    display_label: t.strategy ? `${t.symbol} ${t.strategy}` : String(t.symbol), price: (t.entry_price as number | null) ?? null });
  await safeRecord(traded);
  return NextResponse.json({
    ok: true, snapshot: !!account, snapshot_id,
    ...(account && Array.isArray(account.open_positions) ? { open_positions_upserted: (account.open_positions as O[]).length } : {}),
    trades_upserted: trades.length, trade_ids: (trades as O[]).map((t) => t.id), strategies_upserted: strategies.length,
    ...(decisions.length ? { decisions_upserted: decisions.length, decision_ids: decisions.map((d) => d.id) } : {}),
  });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await Promise.all([ensurePortfolioSchema(), ensureDecisionsSchema()]);
  return NextResponse.json(await loadPortfolio({ decisions: true }));
}
