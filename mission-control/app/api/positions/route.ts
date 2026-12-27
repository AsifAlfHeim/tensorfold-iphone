import { NextResponse } from "next/server";
import { sendApnsAlert } from "@/lib/apns";
import { sql } from "@/lib/db";
import { bad, guardRead, num, readIngest, str } from "@/lib/http";
import { ensurePositionsSchema } from "@/lib/migrate";
import { parseThoughtProcess } from "@/lib/decisions";
import { parseHouseMoneyFields } from "@/lib/houseMoney";
import { deriveSymbol, first, normalizePositionRow, parseOptionFields } from "@/lib/options";

export const dynamic = "force-dynamic";
const STATUSES = ["open", "closed", "stopped", "target_hit"];

/** Read-only mirror of positions held elsewhere (equity, single option, or multi-leg option strategy).
 *  Upserts the open row for (symbol, side). Equity payloads are unchanged. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const opt = parseOptionFields(b);
  if (typeof opt === "string") return bad(opt);
  const isOption = opt.instrument_type !== "equity";
  const symbol = str(b.symbol)?.toUpperCase() ?? (isOption ? deriveSymbol(opt) : null);
  const side = str(b.side) ?? (isOption ? (opt.net_type === "credit" ? "short" : "long") : null);
  const qty = num(first(b, ["qty", "quantity"])) ?? (isOption && opt.legs.length ? Math.min(...opt.legs.map((l) => l.qty)) : null);
  const entry = num(first(b, ["avg_entry", "entry"]))
    ?? (isOption ? (opt.net_debit_credit !== null ? Math.abs(opt.net_debit_credit) : 0) : null);
  const target = num(first(b, ["target_price", "target", "profit_target", "profitTarget"]));
  const stop = num(first(b, ["stop_price", "stop", "stop_loss"]));
  const status = str(b.status) ?? "open";
  const thought = parseThoughtProcess(b);
  const tp = thought ? JSON.stringify(thought) : null;
  if (!symbol || (side !== "long" && side !== "short") || qty === null || entry === null)
    return bad("symbol, side(long|short), qty, avg_entry required");
  if (!STATUSES.includes(status)) return bad("invalid status");
  const hm = parseHouseMoneyFields(b);
  if (typeof hm === "string") return bad(hm);
  // null => keep existing value (never overwrite stored house-money state when the payload omits it).
  const so = hm.scaled_out ?? null, icr = hm.initial_cost_recovered ?? null;
  const hasCt = hm.contracts_trimmed !== undefined, ct = hm.contracts_trimmed ?? null;
  await ensurePositionsSchema();
  const db = sql();
  if (status !== "open") {
    await db`UPDATE position_monitors SET status = ${status}, live_pnl = COALESCE(${opt.live_pnl}, live_pnl),
             scaled_out = COALESCE(${so}::boolean, scaled_out), initial_cost_recovered = COALESCE(${icr}::boolean, initial_cost_recovered),
             contracts_trimmed = CASE WHEN ${hasCt}::boolean THEN ${ct}::integer ELSE contracts_trimmed END,
             thought_process = COALESCE(${tp}::jsonb, thought_process), updated_at = now()
             WHERE symbol = ${symbol} AND side = ${side} AND status = 'open'`;
    if (status === "stopped" || status === "target_hit") {
      const label = status === "target_hit" ? "Target Hit" : "Stop Triggered";
      const what = opt.strategy_name ? `${opt.strategy_name} ` : "";
      await sendApnsAlert({
        title: `Alena ${label}: ${symbol}`,
        body: `${what}${symbol} (${side}, qty ${qty}) marked ${status}.`,
        sound: "default",
        data: { event_type: "position", symbol, side, status, instrument_type: opt.instrument_type },
      }).catch(() => null);
    }
    return NextResponse.json({ ok: true, closed: true });
  }
  await db`
    INSERT INTO position_monitors (symbol, side, qty, avg_entry, target_price, stop_price, trailing_stop, status,
      instrument_type, underlying, strategy_name, legs, net_debit_credit, net_type, live_pnl, dte, thought_process,
      scaled_out, initial_cost_recovered, contracts_trimmed)
    VALUES (${symbol}, ${side}, ${qty}, ${entry}, ${target}, ${stop}, ${num(b.trailing_stop)}, 'open',
      ${opt.instrument_type}, ${opt.underlying}, ${opt.strategy_name}, ${JSON.stringify(opt.legs)}::jsonb,
      ${opt.net_debit_credit}, ${opt.net_type}, ${opt.live_pnl}, ${opt.dte}, ${tp}::jsonb,
      COALESCE(${so}::boolean, FALSE), COALESCE(${icr}::boolean, FALSE), ${ct}::integer)
    ON CONFLICT (symbol, side) WHERE status = 'open' DO UPDATE SET qty = EXCLUDED.qty, avg_entry = EXCLUDED.avg_entry,
      target_price = EXCLUDED.target_price, stop_price = EXCLUDED.stop_price,
      trailing_stop = EXCLUDED.trailing_stop, instrument_type = EXCLUDED.instrument_type,
      underlying = EXCLUDED.underlying, strategy_name = EXCLUDED.strategy_name, legs = EXCLUDED.legs,
      net_debit_credit = EXCLUDED.net_debit_credit, net_type = EXCLUDED.net_type, live_pnl = EXCLUDED.live_pnl,
      dte = EXCLUDED.dte,
      scaled_out = COALESCE(${so}::boolean, position_monitors.scaled_out),
      initial_cost_recovered = COALESCE(${icr}::boolean, position_monitors.initial_cost_recovered),
      contracts_trimmed = CASE WHEN ${hasCt}::boolean THEN ${ct}::integer ELSE position_monitors.contracts_trimmed END,
      thought_process = COALESCE(EXCLUDED.thought_process, position_monitors.thought_process), updated_at = now()`;
  return NextResponse.json({ ok: true });
}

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
  return NextResponse.json({ positions: (rows ?? []).map(normalizePositionRow) });
}
