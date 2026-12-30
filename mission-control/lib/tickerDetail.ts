import { sql } from "./db";
import { ensureMarketBarsSchema, ensureMarketSchema, ensurePositionsSchema, ensureShadowClean, ensureWatchlistSchema } from "./migrate";
import { isObj, num, str } from "./http";
import { confidenceFraction, parseKeyLevels, parseMacd } from "./marketFields";
import { lastCloses, withUnderlyingPrices } from "./underlyingPrice";
import { isOptionPosition, mergePositions, normalizeOpenPosition, normalizePositionRow, underlyingOf } from "./options";
import { currentSession, fetchLiveQuote, type LiveQuote } from "./marketBars";
import { isSnapshotStale, quoteTime } from "./marketCalendar";
import { isVixStrategy } from "./queries";
import { tradeStats } from "./scorecard";
import { isCoreSymbol, normalizeTicker } from "./watchlist";

type Row = Record<string, any>;
const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };
const parseJson = (v: unknown): unknown => { if (typeof v !== "string") return v; try { return JSON.parse(v); } catch { return null; } };
const r2 = (x: number) => Math.round(x * 100) / 100;

export const tickerSymbol = (v: unknown) => normalizeTicker(typeof v === "string" ? decodeURIComponent(v) : v);

/** market_snapshots row -> ticker snapshot. Fields the DB does not hold stay null (never fabricated). */
export function toSnapshot(r: Row | null | undefined) {
  if (!r) return null;
  const macd = parseMacd(parseJson(r.macd));
  const kl = parseKeyLevels(parseJson(r.key_levels));
  const price = num(r.price) || null, change = price === null ? null : num(r.day_change); // a change without a price is not a quote
  return {
    symbol: String(r.symbol).toUpperCase(), price, open: num(r.open ?? r.day_open),
    prev_close: num(r.prev_close) ?? (price !== null && change !== null ? r2(price - change) : null),
    day_change: change, day_change_pct: price === null ? null : num(r.day_change_pct), day_high: num(r.day_high), day_low: num(r.day_low),
    volume: num(r.volume), rvol: num(r.rvol), atr: num(r.atr), rsi_14: num(r.rsi_14),
    macd: macd?.line ?? null, macd_signal: macd?.signal ?? null, macd_hist: macd?.histogram ?? null,
    trend_strength: num(r.trend_strength), vwap: num(r.vwap), ema9: num(r.ema9), ema20: num(r.ema20),
    orb_high: num(r.orb_high), orb_low: num(r.orb_low),
    support: kl?.support ?? [], resistance: kl?.resistance ?? [], key_levels: kl, regime: str(r.regime),
    updated_at: iso(r.updated_at), quote_as_of: iso(r.quote_as_of),
  };
}

export function toNews(r: Row, symbol: string) {
  const score = num(r.score), move = num(r.predicted_move_pct);
  return {
    id: r.id === undefined || r.id === null ? null : Number(r.id), title: String(r.headline ?? r.title ?? ""), source: str(r.source),
    url: str(r.url), published_at: iso(r.published_at),
    sentiment: score === null ? null : score > 0.1 ? "bullish" : score < -0.1 ? "bearish" : "neutral",
    impact_score: score,
    predicted_impact: move === null && confidenceFraction(r.confidence) === null && !str(r.rationale) ? null
      : { move_pct: move, confidence: confidenceFraction(r.confidence), scored_by: str(r.scored_by), rationale: str(r.rationale) },
    symbols: [...new Set([str(r.symbol)?.toUpperCase() ?? symbol, symbol])],
  };
}

export function buildShadow(symbol: string, trades: Row[]) {
  const by = new Map<string, { name: string; parked: boolean; pnls: number[] }>();
  for (const t of trades) {
    if (isVixStrategy(t.strategy_id) || String(t.symbol ?? "").toUpperCase() !== symbol) continue;
    const id = String(t.strategy_id);
    const e = by.get(id) ?? { name: String(t.name ?? id), parked: t.parked !== false, pnls: [] };
    if (t.closed_at && num(t.pnl) !== null) e.pnls.push(num(t.pnl)!);
    by.set(id, e);
  }
  const strategies = [...by].map(([id, e]) => {
    const s = tradeStats(e.pnls);
    return { id, strategy: e.name, trades: s.tradeCount, wins: s.wins, losses: s.losses, win_rate: s.winRate, total_pnl: s.totalPnl,
      avg_pnl: s.tradeCount ? r2(s.totalPnl / s.tradeCount) : null, profit_factor: s.profitFactor, status: e.parked ? "parked" : "live" };
  }).sort((a, b) => b.total_pnl - a.total_pnl);
  const all = tradeStats(strategies.length ? [...by.values()].flatMap((e) => e.pnls) : []);
  return { symbol, strategies, total_trades: all.tradeCount, total_pnl: all.totalPnl, win_rate: all.winRate };
}

const matches = (p: Row, symbol: string) => String(p.symbol ?? "").toUpperCase() === symbol || underlyingOf(p) === symbol;

/** Normalized open positions on the symbol from position_monitors + latest brokerage open_positions, de-duplicated by contract. */
export function buildPositions(symbol: string, monitors: Row[], openPositions: unknown[]) {
  const mine = (p: Row) => (!p.status || p.status === "open") && matches(p, symbol);
  // A brokerage row that fails validation is still exposure: show it flagged rather than reporting flat.
  const brokerage = (openPositions ?? []).flatMap((raw, i): Row[] => {
    const p = normalizeOpenPosition(raw, i);
    return typeof p !== "string" ? [p] : isObj(raw) ? [{ ...normalizePositionRow(raw), data_error: p }] : [];
  });
  return mergePositions((monitors ?? []).map((m) => normalizePositionRow(m)).filter(mine), brokerage.filter(mine)).map((p: Row): Row => {
    const entry = num(p.entry_price ?? p.avg_entry), current = num(p.current_price ?? p.mark_price ?? p.price);
    const upnl = num(p.unrealized_pnl ?? p.live_pnl);
    const qty = num(p.qty);
    const upct = num(p.unrealized_pnl_pct) ?? (upnl !== null && entry && qty ? r2((upnl / Math.abs(entry * qty * (isOptionPosition(p) ? 100 : 1))) * 100) : null);
    return { ...p, symbol: String(p.symbol ?? symbol).toUpperCase(), underlying: p.underlying ?? (isOptionPosition(p) ? underlyingOf(p) : null),
      strategy: p.strategy ?? p.strategy_name ?? null, entry_price: entry, current_price: current,
      target_price: num(p.target_price), stop_price: num(p.stop_price ?? p.stop_loss),
      unrealized_pnl: upnl, unrealized_pnl_pct: upct, is_option: isOptionPosition(p), source: p.source };
  });
}

/** Snapshot-shaped object from a live Yahoo quote, for symbols the watcher has not snapshotted yet. Indicators stay null. */
export function snapshotFromQuote(q: LiveQuote): NonNullable<ReturnType<typeof toSnapshot>> {
  return { symbol: q.symbol, price: q.price, open: q.open, prev_close: q.prev_close, day_change: q.day_change, day_change_pct: q.day_change_pct,
    day_high: q.day_high, day_low: q.day_low, volume: q.volume, rvol: null, atr: null, rsi_14: null, macd: null, macd_signal: null, macd_hist: null,
    trend_strength: null, vwap: null, ema9: null, ema20: null, orb_high: null, orb_low: null, support: [], resistance: [], key_levels: null, regime: null,
    updated_at: q.quote_as_of, quote_as_of: q.quote_as_of };
}

export async function loadTickerDetail(symbol: string, fetcher: typeof fetch = fetch) {
  await Promise.all([ensureMarketSchema(), ensureMarketBarsSchema(), ensureWatchlistSchema(), ensurePositionsSchema(), ensureShadowClean()]);
  const db = sql();
  const like = `%${symbol}%`;
  const [snaps, wl, news, shadow, monitors, pf] = (await Promise.all([
    db`SELECT * FROM market_snapshots WHERE symbol = ${symbol} ORDER BY updated_at DESC LIMIT 1`,
    db`SELECT symbol, core FROM watchlist_symbols WHERE symbol = ${symbol}`,
    db`SELECT * FROM news_catalysts WHERE UPPER(symbol) = ${symbol} OR (symbol IS NULL AND headline ILIKE ${like})
      ORDER BY published_at DESC LIMIT 25`,
    db`SELECT t.strategy_id, t.symbol, t.pnl, t.closed_at, s.name, s.parked FROM shadow_trades t
      JOIN shadow_strategies s ON s.id = t.strategy_id WHERE UPPER(t.symbol) = ${symbol} ORDER BY t.opened_at ASC LIMIT 5000`,
    db`SELECT * FROM position_monitors WHERE status = 'open' AND (UPPER(symbol) = ${symbol} OR UPPER(underlying) = ${symbol}) ORDER BY symbol`,
    db`SELECT meta FROM portfolio_snapshots ORDER BY updated_at DESC, id DESC LIMIT 1`,
  ])) as Row[][];
  const meta = parseJson(pf?.[0]?.meta);
  const open = isObj(meta) && Array.isArray(meta.open_positions) ? meta.open_positions : [];
  const core = isCoreSymbol(symbol), dbSnap = toSnapshot(snaps?.[0]);
  // Custom tickers (NVDA, BTC-USD, BRK.B…) often have no snapshot yet: fill in a live Yahoo quote instead of nulls.
  // A snapshot older than 60s during regular hours is stale: overlay live price/change/high/low/volume/timestamp.
  const stale = !!dbSnap?.price && isSnapshotStale(dbSnap.quote_as_of);
  const fetched = dbSnap?.price && !stale ? null : await fetchLiveQuote(symbol, fetcher).catch(() => null);
  const time = quoteTime(fetched?.quote_as_of);
  const live = fetched && (fetched.price ?? 0) > 0 && (!stale || (time !== null && time >= (quoteTime(dbSnap?.quote_as_of) ?? 0))) ? fetched : null;
  const merged = live ? { ...snapshotFromQuote(live), ...Object.fromEntries(Object.entries(dbSnap ?? {}).filter(([, v]) => v !== null && !(Array.isArray(v) && !v.length))) } as NonNullable<typeof dbSnap> & { quote_source?: string } : dbSnap;
  const asOf = live?.quote_as_of ?? null;
  const snapshot = stale && live && merged ? { ...merged, price: live.price, prev_close: live.prev_close ?? merged.prev_close,
    day_change: live.day_change ?? merged.day_change, day_change_pct: live.day_change_pct ?? merged.day_change_pct,
    day_high: live.day_high ?? merged.day_high, day_low: live.day_low ?? merged.day_low, volume: live.volume ?? merged.volume,
    updated_at: asOf, quote_as_of: asOf, quote_source: "live_fallback" } : merged;
  const close = snapshot?.price ? null : await lastCloses([symbol]).then((m) => m.get(symbol) ?? null).catch(() => null);
  return {
    symbol, in_watchlist: core || (wl ?? []).length > 0, is_core: core,
    snapshot,
    quote: snapshot?.price ? { price: snapshot.price, prev_close: snapshot.prev_close, day_change: snapshot.day_change, day_change_pct: snapshot.day_change_pct,
      day_high: snapshot.day_high, day_low: snapshot.day_low, as_of: snapshot.quote_as_of, source: live ? "yahoo" : "snapshot" } : null,
    session: live?.session ?? currentSession(),
    /** Latest stored bar close, only when the snapshot has no price. Label it "Last close", not live. */
    last_close: close,
    news: (news ?? []).map((r) => toNews(r, symbol)),
    shadow: buildShadow(symbol, shadow ?? []),
    positions: await withUnderlyingPrices(buildPositions(symbol, monitors ?? [], open)),
  };
}
export type TickerDetail = Awaited<ReturnType<typeof loadTickerDetail>>;
