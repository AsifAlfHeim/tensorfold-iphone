import { sql } from "./db";
import { num } from "./http";
import { isOptionPosition, underlyingOf } from "./options";

type Row = Record<string, unknown>;
export type LastClose = { price: number; at: string | null };

/** Latest stored bar close per symbol (any timeframe). Empty on failure. */
export async function lastCloses(symbols: string[]): Promise<Map<string, LastClose>> {
  const out = new Map<string, LastClose>();
  if (!symbols.length) return out;
  try {
    const rows = ((await sql()`SELECT DISTINCT ON (symbol) symbol, close, ts FROM market_bars WHERE symbol = ANY(${symbols}::text[]) ORDER BY symbol, ts DESC`) ?? []) as Row[];
    for (const r of rows) {
      const price = num(r.close), at = new Date(r.ts as string);
      if (price !== null && price > 0 && r.symbol) out.set(String(r.symbol).toUpperCase(), { price, at: Number.isFinite(at.getTime()) ? at.toISOString() : null });
    }
  } catch (e) { console.error("[last-close]", e instanceof Error ? e.message : "query failed"); }
  return out;
}

/** Adds `underlying_price` + source to option rows (snapshot, else last bar close) so Greeks work when the live quote is missing. */
export async function withUnderlyingPrices<T extends Row>(positions: T[]): Promise<T[]> {
  const syms = [...new Set(positions.filter(isOptionPosition).map(underlyingOf))].filter(Boolean);
  if (!syms.length) return positions;
  const px = new Map<string, number>();
  try {
    for (const r of ((await sql()`SELECT symbol, price FROM market_snapshots WHERE symbol = ANY(${syms}::text[])`) ?? []) as Row[]) {
      const p = num(r.price);
      if (p !== null && p > 0 && r.symbol) px.set(String(r.symbol).toUpperCase(), p);
    }
  } catch (e) { console.error("[underlying-price]", e instanceof Error ? e.message : "query failed"); }
  const last = await lastCloses(syms.filter((s) => !px.has(s)));
  return positions.map((p) => {
    if (!isOptionPosition(p)) return p;
    const u = underlyingOf(p), live = px.get(u), bar = last.get(u);
    return { ...p, underlying_price: live ?? bar?.price ?? null, underlying_price_source: live ? "snapshot" : bar ? "last_close" : null, underlying_price_at: live ? null : bar?.at ?? null };
  });
}
