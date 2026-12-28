import { NextResponse } from "next/server";
import { bad, guardRead, readIngest, todayEt } from "@/lib/http";
import { ensureMarketBarsSchema, ensureMarketSchema, ensurePositionsSchema } from "@/lib/migrate";
import { isCalendarDate, isTradingDay } from "@/lib/marketCalendar";
import { loadBars, parseBarsBody, parseRange, RANGE_INTERVALS, upsertBars } from "@/lib/marketBars";
import { normalizeTicker } from "@/lib/watchlist";

export const dynamic = "force-dynamic";

/** GET /api/market/bars?symbol=SPY&range=1d|5d|1m[&interval=1m|5m|15m|1d][&date=YYYY-MM-DD]. `date` replays one session (5m by default). */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const symbol = normalizeTicker(q.get("symbol") ?? "SPY");
  if (!symbol) return bad("invalid symbol");
  const range = parseRange(q.get("range"));
  if (!range) return bad("range must be 1d|5d|1m");
  const date = q.get("date") || null, interval = q.get("interval") || q.get("timeframe") || null;
  if (date && (!isCalendarDate(date) || !isTradingDay(date) || date > todayEt())) return bad("date must be a past or current trading day (YYYY-MM-DD)");
  const allowed = date ? ["1m", "5m", "15m"] : RANGE_INTERVALS[range];
  if (interval && !allowed.includes(interval)) return bad(`interval must be ${allowed.join("|")} for ${date ? "a replay date" : `range ${range}`}`);
  await Promise.all([ensureMarketBarsSchema(), ensureMarketSchema(), ensurePositionsSchema()]);
  try {
    return NextResponse.json(await loadBars(symbol, range, fetch, { interval, date }));
  } catch (e) {
    console.error("[bars] load failed", symbol, e instanceof Error ? e.message : e);
    // Structured empty state, never a 500: the chart shows a readable banner and retries on the next refresh.
    return NextResponse.json({ symbol, range, timeframe: interval ?? null, source: "none", fallback: null, bars: [], overlays: { orb_high: null, orb_low: null, support: [], resistance: [], position: null },
      stats: {}, last_bar_at: null, session_date: null, is_stale: true, note: `Bars for ${symbol} are temporarily unavailable.` });
  }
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
