import { NextResponse } from "next/server";
import { bad, guardRead, readIngest } from "@/lib/http";
import { ensureMarketBarsSchema, ensureMarketSchema, ensurePositionsSchema } from "@/lib/migrate";
import { loadBars, parseBarsBody, parseRange, upsertBars } from "@/lib/marketBars";
import { normalizeTicker } from "@/lib/watchlist";

export const dynamic = "force-dynamic";

/** GET /api/market/bars?symbol=SPY&range=1d|5d|1m */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const symbol = normalizeTicker(q.get("symbol") ?? "SPY");
  if (!symbol) return bad("invalid symbol");
  const range = parseRange(q.get("range"));
  if (!range) return bad("range must be 1d|5d|1m");
  await Promise.all([ensureMarketBarsSchema(), ensureMarketSchema(), ensurePositionsSchema()]);
  return NextResponse.json(await loadBars(symbol, range));
}

/** POST { symbol, timeframe?, bars:[...] } or { bars:[{ symbol, timeframe?, ... }] } */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const bars = parseBarsBody(r.body);
  if (typeof bars === "string") return bad(bars);
  await ensureMarketBarsSchema();
  return NextResponse.json({ ok: true, bars_upserted: await upsertBars(bars) });
}
