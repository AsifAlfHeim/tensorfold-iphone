import { NextResponse } from "next/server";
import { inferAssetClass, safeRecord } from "@/lib/tickerHistory";
import { sendApnsAlert } from "@/lib/apns";
import { sql } from "@/lib/db";
import { bad, guardRead, num, readIngest, str } from "@/lib/http";
import { ensurePositionsSchema } from "@/lib/migrate";
import { parseThoughtProcess } from "@/lib/decisions";
import { parseHouseMoneyFields } from "@/lib/houseMoney";
import { contractKey, contractLabel, deriveSymbol, first, normalizePositionRow, parseOptionFields } from "@/lib/options";
import { etClock } from "@/lib/marketCalendar";
import { isStalePositionRow } from "@/lib/portfolioData";
import { withUnderlyingQuotes } from "@/lib/underlyingPrice";

export const dynamic = "force-dynamic";
const STATUSES = ["open", "closed", "stopped", "target_hit"];

/** Read-only mirror of positions held elsewhere (equity, single option, or multi-leg option strategy).
 *  Upserts the open row for (symbol, side). Option rows are matched by contract, so two strikes never share a row. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const opt = parseOptionFields(b);
  if (typeof opt === "string") return bad(opt);
  const isOption = opt.instrument_type !== "equity";
  const baseSymbol = str(b.symbol)?.toUpperCase() ?? (isOption ? deriveSymbol(opt) : null);
  const side = str(b.side) ?? (isOption ? (opt.net_type === "credit" ? "short" : "long") : null);
  const qty = num(first(b, ["qty", "quantity"])) ?? (isOption && opt.legs.length ? Math.min(...opt.legs.map((l) => l.qty)) : null);
  // 0 marks "entry unknown" for options (the column is NOT NULL); readers treat it as missing, never as a free position.
  const legEntry = opt.legs.length === 1 ? opt.legs[0].entry_price : null;
  const entry = num(first(b, ["avg_entry", "avg_price", "entry_price", "entry"]))
    ?? (isOption ? (opt.net_debit_credit !== null ? Math.abs(opt.net_debit_credit) : legEntry ?? 0) : null);
  const target = num(first(b, ["target_price", "target", "profit_target", "profitTarget"]));
  const stop = num(first(b, ["stop_price", "stop", "stop_loss"]));
  const status = str(b.status) ?? "open";
  const thought = parseThoughtProcess(b);
  const tp = thought ? JSON.stringify(thought) : null;
  if (!baseSymbol || (side !== "long" && side !== "short") || qty === null || entry === null)
    return bad("symbol, side(long|short), qty, avg_entry required");
  if (isOption && (qty <= 0 || !Number.isInteger(qty))) return bad("option qty must be a positive whole number of contracts");
  if (!STATUSES.includes(status)) return bad("invalid status");
  const hm = parseHouseMoneyFields(b);
  if (typeof hm === "string") return bad(hm);
  // null => keep existing value (never overwrite stored house-money state when the payload omits it).
  const so = hm.scaled_out ?? null, icr = hm.initial_cost_recovered ?? null;
  const hasCt = hm.contracts_trimmed !== undefined, ct = hm.contracts_trimmed ?? null;
  await ensurePositionsSchema();
  const db = sql();
  const symbol = isOption && opt.legs.length ? await resolveOptionSymbol(baseSymbol, side, { ...opt, symbol: baseSymbol }, status !== "open") : baseSymbol;
  if (status !== "open") {
    const updated = (isOption
      ? await db`UPDATE position_monitors SET status = ${status}, live_pnl = COALESCE(${opt.live_pnl}, live_pnl),
             scaled_out = COALESCE(${so}::boolean, scaled_out), initial_cost_recovered = COALESCE(${icr}::boolean, initial_cost_recovered),
             contracts_trimmed = CASE WHEN ${hasCt}::boolean THEN ${ct}::integer ELSE contracts_trimmed END,
             thought_process = COALESCE(${tp}::jsonb, thought_process), updated_at = now()
             WHERE symbol = ${symbol} AND side = ${side} AND status = 'open' AND COALESCE(instrument_type, 'equity') <> 'equity'
             RETURNING id`
      : await db`UPDATE position_monitors SET status = ${status}, live_pnl = COALESCE(${opt.live_pnl}, live_pnl),
             scaled_out = COALESCE(${so}::boolean, scaled_out), initial_cost_recovered = COALESCE(${icr}::boolean, initial_cost_recovered),
             contracts_trimmed = CASE WHEN ${hasCt}::boolean THEN ${ct}::integer ELSE contracts_trimmed END,
             thought_process = COALESCE(${tp}::jsonb, thought_process), updated_at = now()
             WHERE symbol = ${symbol} AND side = ${side} AND status = 'open' AND COALESCE(instrument_type, 'equity') = 'equity'
             RETURNING id`) as Record<string, unknown>[];
    const closed = Array.isArray(updated) && updated.length > 0;
    if (closed && (status === "stopped" || status === "target_hit")) {
      const label = status === "target_hit" ? "Target Hit" : "Stop Triggered";
      const what = opt.strategy_name ? `${opt.strategy_name} ` : "";
      await sendApnsAlert({
        title: `Alena ${label}: ${symbol}`,
        body: `${what}${symbol} (${side}, qty ${qty}) marked ${status}.`,
        sound: "default",
        data: { event_type: "position", symbol, side, status, instrument_type: opt.instrument_type },
      }).catch(() => null);
    }
    if (closed) {
      await safeRecord([{ symbol: isOption ? (opt.underlying ?? baseSymbol) : baseSymbol, event_type: "traded", source: "positions",
        asset_class: inferAssetClass(baseSymbol, { legs: opt.legs, instrumentType: opt.instrument_type }), legs: opt.legs,
        display_label: opt.strategy_name ? `${opt.underlying ?? baseSymbol} ${opt.strategy_name}` : isOption ? symbol : null, price: entry || null }]);
    }
    return NextResponse.json({ ok: true, closed });
  }
  await db`
    INSERT INTO position_monitors (symbol, side, qty, avg_entry, target_price, stop_price, trailing_stop, status,
      instrument_type, underlying, strategy_name, legs, net_debit_credit, net_type, live_pnl, dte, thought_process,
      scaled_out, initial_cost_recovered, contracts_trimmed, iv)
    VALUES (${symbol}, ${side}, ${qty}, ${entry}, ${target}, ${stop}, ${num(b.trailing_stop)}, 'open',
      ${opt.instrument_type}, ${opt.underlying}, ${opt.strategy_name}, ${JSON.stringify(opt.legs)}::jsonb,
      ${opt.net_debit_credit}, ${opt.net_type}, ${opt.live_pnl}, ${opt.dte}, ${tp}::jsonb,
      COALESCE(${so}::boolean, FALSE), COALESCE(${icr}::boolean, FALSE), ${ct}::integer, ${opt.iv})
    ON CONFLICT (symbol, side) WHERE status = 'open' DO UPDATE SET qty = EXCLUDED.qty, avg_entry = EXCLUDED.avg_entry,
      target_price = EXCLUDED.target_price, stop_price = EXCLUDED.stop_price,
      trailing_stop = EXCLUDED.trailing_stop, instrument_type = EXCLUDED.instrument_type,
      underlying = EXCLUDED.underlying, strategy_name = EXCLUDED.strategy_name, legs = EXCLUDED.legs,
      net_debit_credit = EXCLUDED.net_debit_credit, net_type = EXCLUDED.net_type, live_pnl = EXCLUDED.live_pnl,
      dte = EXCLUDED.dte, iv = COALESCE(EXCLUDED.iv, position_monitors.iv),
      scaled_out = COALESCE(${so}::boolean, position_monitors.scaled_out),
      initial_cost_recovered = COALESCE(${icr}::boolean, position_monitors.initial_cost_recovered),
      contracts_trimmed = CASE WHEN ${hasCt}::boolean THEN ${ct}::integer ELSE position_monitors.contracts_trimmed END,
      thought_process = COALESCE(EXCLUDED.thought_process, position_monitors.thought_process), updated_at = now()`;
  await safeRecord([{ symbol: isOption ? (opt.underlying ?? baseSymbol) : baseSymbol, event_type: "traded", source: "positions",
    asset_class: inferAssetClass(baseSymbol, { legs: opt.legs, instrumentType: opt.instrument_type }), legs: opt.legs,
    display_label: opt.strategy_name ? `${opt.underlying ?? baseSymbol} ${opt.strategy_name}` : isOption ? symbol : null, price: entry || null }]);
  return NextResponse.json({ ok: true });
}

/** The stored key for this contract: the open row already holding the same legs, else the base symbol,
 *  suffixed with the contract when that symbol is taken by any other open row (equity shares or a different strike/expiry),
 *  or when closing an option whose contract is not currently open (so a close never hits shares at base). */
async function resolveOptionSymbol(base: string, side: string, p: Record<string, unknown>, closing = false): Promise<string> {
  const key = contractKey(p);
  if (!key) return base;
  const open = ((await sql()`SELECT symbol, underlying, legs, instrument_type FROM position_monitors WHERE status = 'open' AND side = ${side}
    AND (symbol = ${base} OR symbol LIKE ${`${base} · %`} OR underlying = ${p.underlying ?? null})`) ?? []) as Record<string, unknown>[];
  const same = open.find((r) => contractKey(r) === key);
  if (same) return String(same.symbol);
  const taken = open.find((r) => r.symbol === base);
  // An option stored without legs cannot be told apart from this contract, so keep updating and closing that row.
  if (taken && isOptionRow(taken) && !contractKey(taken)) return base;
  return taken || closing ? `${base} · ${contractLabel(p)}` : base;
}

const isOptionRow = (r: Record<string, unknown>) => (r.instrument_type ?? "equity") !== "equity";

/** Trim/update callers may use PATCH; semantics are identical to POST. */
export async function PATCH(req: Request) {
  return POST(req);
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensurePositionsSchema();
  const status = new URL(req.url).searchParams.get("status") ?? "open";
  const rows = (status === "all"
    ? await sql()`SELECT * FROM position_monitors ORDER BY symbol`
    : await sql()`SELECT * FROM position_monitors WHERE status = ${status} ORDER BY symbol`) as Record<string, unknown>[];
  // "open" means open now: drop rows whose contracts already expired. Explicit status=closed|all queries stay unfiltered.
  const today = etClock(new Date()).date;
  const current = status === "open" ? (rows ?? []).filter((r) => !isStalePositionRow(r, today)) : rows ?? [];
  const { positions, underlying_quotes } = await withUnderlyingQuotes(current.map((r) => normalizePositionRow(r)));
  return NextResponse.json({ positions, underlying_quotes });
}
