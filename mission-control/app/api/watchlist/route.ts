import { NextResponse } from "next/server";
import { authorize } from "@/lib/auth";
import { sql } from "@/lib/db";
import { bad, guardRead, isObj, str, unauthorized } from "@/lib/http";
import { ensureWatchlistSchema } from "@/lib/migrate";
import { loadWatchlist } from "@/lib/watchlistData";
import { CORE_SYMBOLS, isCoreSymbol, normalizeTicker, watchlistSymbols } from "@/lib/watchlist";

export const dynamic = "force-dynamic";
type Row = Record<string, unknown>;

const payload = (items: Row[]) => ({ symbols: watchlistSymbols(items), core_symbols: [...CORE_SYMBOLS], items });

async function readBody(req: Request): Promise<{ raw: string; body: Row } | Response> {
  const raw = await req.text();
  if (!authorize(req, raw)) return unauthorized();
  if (!raw.trim()) return { raw, body: {} };
  try {
    const body = JSON.parse(raw);
    return isObj(body) ? { raw, body } : bad("body must be a JSON object");
  } catch {
    return bad("invalid JSON");
  }
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  return NextResponse.json(payload(await loadWatchlist()));
}

/** Add/update a ticker. Session cookie (dashboard), Bearer INGEST_API_KEY, or HMAC. */
export async function POST(req: Request) {
  const r = await readBody(req);
  if (r instanceof Response) return r;
  const symbol = normalizeTicker(r.body.symbol);
  if (!symbol) return bad("symbol must be a ticker like NVDA or BRK.B");
  const core = isCoreSymbol(symbol);
  await ensureWatchlistSchema();
  const rows = (await sql()`
    INSERT INTO watchlist_symbols (symbol, core, added_by, notes)
    VALUES (${symbol}, ${core}, ${str(r.body.added_by) ?? "user"}, ${str(r.body.notes)})
    ON CONFLICT (symbol) DO UPDATE SET notes = COALESCE(EXCLUDED.notes, watchlist_symbols.notes),
      core = watchlist_symbols.core OR EXCLUDED.core
    RETURNING symbol, core, added_by, notes, added_at`) as Row[];
  const item = rows?.[0] ?? { symbol, core, added_by: str(r.body.added_by) ?? "user", notes: str(r.body.notes), added_at: null };
  const items = await loadWatchlist();
  return NextResponse.json({ ok: true, symbol, item, symbols: watchlistSymbols(items) });
}

/** Remove a custom ticker (?symbol=NVDA or { symbol }). Core symbols are rejected. */
export async function DELETE(req: Request) {
  const r = await readBody(req);
  if (r instanceof Response) return r;
  const rawSym = new URL(req.url).searchParams.get("symbol") ?? r.body.symbol;
  const symbol = normalizeTicker(rawSym);
  if (!symbol) return bad("symbol required");
  if (isCoreSymbol(symbol)) return bad("Cannot remove core symbol");
  await ensureWatchlistSchema();
  const db = sql();
  await db`DELETE FROM watchlist_symbols WHERE symbol = ${symbol} AND core = FALSE`;
  await db`DELETE FROM market_snapshots WHERE symbol = ${symbol} AND symbol <> ALL(${[...CORE_SYMBOLS]}::text[])`;
  const items = await loadWatchlist();
  return NextResponse.json({ ok: true, removed: symbol, symbols: watchlistSymbols(items) });
}
