import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { ensureMarketBarsSchema, ensureMarketSchema } from "@/lib/migrate";
import { parseBarsBody, upsertBars } from "@/lib/marketBars";
import { orderQuotes } from "@/lib/queries";
import { bad, guardRead, isObj, num, readIngest, str, ts } from "@/lib/http";
import { latestSession } from "@/lib/marketCalendar";
import { first } from "@/lib/options";
import { withLiveFallback } from "@/lib/marketLive";
import { watchlistSymbols } from "@/lib/watchlist";
import { loadWatchlist } from "@/lib/watchlistData";
import { parseKeyLevels, parseMacd } from "@/lib/marketFields";

export const dynamic = "force-dynamic";

const QUOTE_KEYS = ["quote_as_of", "as_of", "quote_time", "timestamp"];
const OPTIONAL_NUMS = ["vwap", "orb_high", "orb_low", "ema9", "ema20", "rvol", "atr",
  "day_change", "day_change_pct", "day_high", "day_low", "volume", "rsi_14", "trend_strength"];

/** Body: a snapshot object or { snapshots: [...] }. Rich fields are optional (legacy payloads unchanged). */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const hasBars = r.body.bars !== undefined;
  const bars = hasBars ? parseBarsBody(r.body) : [];
  if (typeof bars === "string") return bad(bars);
  // Bars-only payloads (no snapshot fields) skip snapshot handling entirely.
  const barsOnly = hasBars && !Array.isArray(r.body.snapshots) && r.body.price === undefined;
  const items = barsOnly ? [] : Array.isArray(r.body.snapshots) ? r.body.snapshots : [r.body];
  if (!barsOnly && !items.length) return bad("snapshots must not be empty");
  // Validate the whole batch before writing so one bad row cannot leave a partial upsert behind.
  for (const s of items) {
    if (!isObj(s)) return bad("snapshot must be an object");
    const time = first(s, QUOTE_KEYS);
    if (time != null && (!ts(time) || Date.parse(String(time)) > Date.now() + 60_000)) return bad("invalid quote timestamp");
    if (!str(s.symbol) || num(s.price) === null) return bad("symbol and price required");
    for (const k of OPTIONAL_NUMS)
      if (s[k] !== undefined && s[k] !== null && s[k] !== "" && num(s[k]) === null) return bad(`${k} must be a number`);
    if (s.rsi_14 != null && (num(s.rsi_14)! < 0 || num(s.rsi_14)! > 100)) return bad("rsi_14 must be 0..100");
    if (s.trend_strength != null && (num(s.trend_strength)! < 0 || num(s.trend_strength)! > 100)) return bad("trend_strength must be 0..100");
    if (s.macd != null && !parseMacd(s.macd)) return bad("macd must be { line, signal, histogram }");
    if (s.key_levels != null && !parseKeyLevels(s.key_levels)) return bad("key_levels must be { support, resistance }");
  }
  const db = sql();
  if (items.length) await ensureMarketSchema();
  let n = 0;
  for (const s of items as Record<string, unknown>[]) {
    const symbol = str(s.symbol)!.toUpperCase();
    const price = num(s.price)!;
    const vol = num(s.volume);
    const macd = parseMacd(s.macd);
    const levels = parseKeyLevels(s.key_levels);
    const quoteAt = ts(first(s, QUOTE_KEYS));
    const session = latestSession(quoteAt ? new Date(quoteAt) : new Date());
    // A field omitted within the same session keeps its last value; a new session never inherits yesterday's indicators.
    const written = await db`
      INSERT INTO market_snapshots (symbol, price, vwap, orb_high, orb_low, ema9, ema20, rvol, atr, regime,
        day_change, day_change_pct, day_high, day_low, volume, rsi_14, macd, trend_strength, key_levels, updated_at, quote_as_of, session_date)
      VALUES (${symbol}, ${price}, ${num(s.vwap)}, ${num(s.orb_high)}, ${num(s.orb_low)}, ${num(s.ema9)},
        ${num(s.ema20)}, ${num(s.rvol)}, ${num(s.atr)}, ${str(s.regime)},
        ${num(s.day_change)}, ${num(s.day_change_pct)}, ${num(s.day_high)}, ${num(s.day_low)},
        ${vol === null ? null : Math.round(vol)}, ${num(s.rsi_14)}, ${macd ? JSON.stringify(macd) : null}::jsonb,
        ${num(s.trend_strength)}, ${levels ? JSON.stringify(levels) : null}::jsonb, now(),
        ${quoteAt}::timestamptz, ${session}::date)
      ON CONFLICT (symbol) DO UPDATE SET price = EXCLUDED.price,
        vwap = COALESCE(EXCLUDED.vwap, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.vwap END),
        orb_high = COALESCE(EXCLUDED.orb_high, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.orb_high END),
        orb_low = COALESCE(EXCLUDED.orb_low, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.orb_low END),
        ema9 = COALESCE(EXCLUDED.ema9, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.ema9 END),
        ema20 = COALESCE(EXCLUDED.ema20, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.ema20 END),
        rvol = COALESCE(EXCLUDED.rvol, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.rvol END),
        atr = COALESCE(EXCLUDED.atr, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.atr END),
        regime = COALESCE(EXCLUDED.regime, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.regime END),
        day_change = COALESCE(EXCLUDED.day_change, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.day_change END),
        day_change_pct = COALESCE(EXCLUDED.day_change_pct, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.day_change_pct END),
        day_high = COALESCE(EXCLUDED.day_high, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.day_high END),
        day_low = COALESCE(EXCLUDED.day_low, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.day_low END),
        volume = COALESCE(EXCLUDED.volume, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.volume END),
        rsi_14 = COALESCE(EXCLUDED.rsi_14, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.rsi_14 END),
        macd = COALESCE(EXCLUDED.macd, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.macd END),
        trend_strength = COALESCE(EXCLUDED.trend_strength, CASE WHEN market_snapshots.session_date = EXCLUDED.session_date THEN market_snapshots.trend_strength END),
        key_levels = COALESCE(EXCLUDED.key_levels, market_snapshots.key_levels),
        quote_as_of = EXCLUDED.quote_as_of, session_date = EXCLUDED.session_date, updated_at = now()
      WHERE market_snapshots.quote_as_of IS NULL
        OR EXCLUDED.quote_as_of >= market_snapshots.quote_as_of
        OR (EXCLUDED.quote_as_of IS NULL AND EXCLUDED.session_date > market_snapshots.session_date)
        OR market_snapshots.quote_as_of > now() + interval '1 minute'
      RETURNING symbol`;
    n += Array.isArray(written) ? written.length : written.rows.length;
  }
  if (hasBars) {
    await ensureMarketBarsSchema();
    return NextResponse.json({ ok: true, upserted: n, bars_upserted: await upsertBars(bars) });
  }
  return NextResponse.json({ ok: true, upserted: n });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureMarketSchema();
  const rows = (await sql()`SELECT * FROM market_snapshots ORDER BY symbol`) as Record<string, unknown>[];
  const snapshots = await withLiveFallback(orderQuotes(rows));
  const missing = ["SPY", "QQQ"].filter((s) => !snapshots.some((r) => r.symbol === s));
  const watchlist = watchlistSymbols(await loadWatchlist());
  return NextResponse.json({ snapshots, missing_core: missing, watchlist });
}

