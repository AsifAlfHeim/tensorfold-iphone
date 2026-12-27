import { NextResponse } from "next/server";
import { sendApnsAlert } from "@/lib/apns";
import { sql } from "@/lib/db";
import { bad, guardRead, num, readIngest, str } from "@/lib/http";

export const dynamic = "force-dynamic";
const STATUSES = ["open", "closed", "stopped", "target_hit"];

const first = (b: Record<string, unknown>, keys: string[]): unknown => {
  for (const k of keys) if (b[k] !== undefined && b[k] !== null) return b[k];
  return undefined;
};

/** Read-only mirror of positions held elsewhere. Upserts the open row for (symbol, side). */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const symbol = str(b.symbol)?.toUpperCase();
  const side = str(b.side);
  const qty = num(first(b, ["qty", "quantity"]));
  const entry = num(first(b, ["avg_entry", "entry"]));
  const target = num(first(b, ["target_price", "target", "profit_target", "profitTarget"]));
  const stop = num(first(b, ["stop_price", "stop", "stop_loss"]));
  const status = str(b.status) ?? "open";
  if (!symbol || (side !== "long" && side !== "short") || qty === null || entry === null)
    return bad("symbol, side(long|short), qty, avg_entry required");
  if (!STATUSES.includes(status)) return bad("invalid status");
  const db = sql();
  if (status !== "open") {
    await db`UPDATE position_monitors SET status = ${status}, updated_at = now()
             WHERE symbol = ${symbol} AND side = ${side} AND status = 'open'`;
    if (status === "stopped" || status === "target_hit") {
      const label = status === "target_hit" ? "Target Hit" : "Stop Triggered";
      await sendApnsAlert({
        title: `Alena ${label}: ${symbol}`,
        body: `${symbol} (${side}, qty ${qty}) marked ${status}.`,
        sound: "default",
        data: { event_type: "position", symbol, side, status },
      }).catch(() => null);
    }
    return NextResponse.json({ ok: true, closed: true });
  }
  await db`
    INSERT INTO position_monitors (symbol, side, qty, avg_entry, target_price, stop_price, trailing_stop, status)
    VALUES (${symbol}, ${side}, ${qty}, ${entry}, ${target}, ${stop}, ${num(b.trailing_stop)}, 'open')
    ON CONFLICT (symbol, side) WHERE status = 'open' DO UPDATE SET qty = EXCLUDED.qty, avg_entry = EXCLUDED.avg_entry,
      target_price = EXCLUDED.target_price, stop_price = EXCLUDED.stop_price,
      trailing_stop = EXCLUDED.trailing_stop, updated_at = now()`;
  return NextResponse.json({ ok: true });
}

/** Trim/update callers may use PATCH; semantics are identical to POST. */
export async function PATCH(req: Request) {
  return POST(req);
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const status = new URL(req.url).searchParams.get("status") ?? "open";
  if (status === "all")
    return NextResponse.json({ positions: await sql()`SELECT * FROM position_monitors ORDER BY symbol` });
  return NextResponse.json({
    positions: await sql()`SELECT * FROM position_monitors WHERE status = ${status} ORDER BY symbol`,
  });
}
