import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { orderQuotes } from "@/lib/queries";
import { bad, guardRead, isObj, num, readIngest, str } from "@/lib/http";

export const dynamic = "force-dynamic";

/** Body: a snapshot object or { snapshots: [...] }. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const items = Array.isArray(r.body.snapshots) ? r.body.snapshots : [r.body];
  if (!items.length) return bad("snapshots must not be empty");
  // Validate the whole batch before writing so one bad row cannot leave a partial upsert behind.
  for (const s of items) {
    if (!isObj(s)) return bad("snapshot must be an object");
    if (!str(s.symbol) || num(s.price) === null) return bad("symbol and price required");
  }
  const db = sql();
  let n = 0;
  for (const s of items as Record<string, unknown>[]) {
    const symbol = str(s.symbol)!.toUpperCase();
    const price = num(s.price)!;
    await db`
      INSERT INTO market_snapshots (symbol, price, vwap, orb_high, orb_low, ema9, ema20, rvol, atr, regime, updated_at)
      VALUES (${symbol}, ${price}, ${num(s.vwap)}, ${num(s.orb_high)}, ${num(s.orb_low)}, ${num(s.ema9)},
        ${num(s.ema20)}, ${num(s.rvol)}, ${num(s.atr)}, ${str(s.regime)}, now())
      ON CONFLICT (symbol) DO UPDATE SET price = EXCLUDED.price, vwap = EXCLUDED.vwap, orb_high = EXCLUDED.orb_high,
        orb_low = EXCLUDED.orb_low, ema9 = EXCLUDED.ema9, ema20 = EXCLUDED.ema20, rvol = EXCLUDED.rvol,
        atr = EXCLUDED.atr, regime = EXCLUDED.regime, updated_at = now()`;
    n++;
  }
  return NextResponse.json({ ok: true, upserted: n });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const rows = (await sql()`SELECT * FROM market_snapshots ORDER BY symbol`) as Record<string, unknown>[];
  const snapshots = orderQuotes(rows);
  const missing = ["SPY", "QQQ"].filter((s) => !snapshots.some((r) => r.symbol === s));
  return NextResponse.json({ snapshots, missing_core: missing });
}
