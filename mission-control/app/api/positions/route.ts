import { NextResponse } from "next/server";
import { sendApnsAlert } from "@/lib/apns";
import { sql } from "@/lib/db";
import { bad, guardRead, num, readIngest, str } from "@/lib/http";

export const dynamic = "force-dynamic";
const STATUSES = ["open", "closed", "stopped", "target_hit"];

/** Read-only mirror of positions held elsewhere. Upserts the open row for (symbol, side). */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const symbol = str(b.symbol)?.toUpperCase();
  const side = str(b.side);
  const qty = num(b.qty);
  const entry = num(b.avg_entry);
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
    VALUES (${symbol}, ${side}, ${qty}, ${entry}, ${num(b.target_price)}, ${num(b.stop_price)}, ${num(b.trailing_stop)}, 'open')
    ON CONFLICT (symbol, side) WHERE status = 'open' DO UPDATE SET qty = EXCLUDED.qty, avg_entry = EXCLUDED.avg_entry,
      target_price = EXCLUDED.target_price, stop_price = EXCLUDED.stop_price,
      trailing_stop = EXCLUDED.trailing_stop, updated_at = now()`;
  return NextResponse.json({ ok: true });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const status = new URL(req.url).searchParams.get("status") ?? "open";
  return NextResponse.json({
    positions: await sql()`SELECT * FROM position_monitors WHERE status = ${status} ORDER BY symbol`,
  });
}
