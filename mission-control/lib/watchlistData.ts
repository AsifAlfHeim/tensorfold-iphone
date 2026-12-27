import { sql } from "./db";
import { ensureWatchlistSchema } from "./migrate";
import { CORE_SYMBOLS, isCoreSymbol, orderWatchlist } from "./watchlist";

type Row = Record<string, unknown>;

/** Ensures the core symbols exist (idempotent) and returns ordered watchlist rows. */
export async function loadWatchlist(): Promise<Row[]> {
  await ensureWatchlistSchema();
  const db = sql();
  await db`INSERT INTO watchlist_symbols (symbol, core, added_by)
    VALUES ('SPY', TRUE, 'system'), ('QQQ', TRUE, 'system'), ('VIX', TRUE, 'system')
    ON CONFLICT (symbol) DO UPDATE SET core = TRUE`;
  const rows = ((await db`SELECT symbol, core, added_by, notes, added_at FROM watchlist_symbols`) ?? []) as Row[];
  const items: Row[] = rows.filter((r) => typeof r.symbol === "string").map((r) => ({ ...r, core: isCoreSymbol(r.symbol) || r.core === true }));
  for (const s of CORE_SYMBOLS)
    if (!items.some((r) => r.symbol === s)) items.push({ symbol: s, core: true, added_by: "system", notes: null, added_at: null });
  return orderWatchlist(items);
}

