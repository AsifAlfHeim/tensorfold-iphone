import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { bad, guardRead, isDate, num } from "@/lib/http";
import { loadOptionsChain } from "@/lib/optionsChain";
import { defaultIv } from "@/lib/optionsPayoff";

export const dynamic = "force-dynamic";
const SYM = /^[A-Z][A-Z0-9.\-]{0,9}$/;

/** Live chain (Yahoo, 60s cache) with a synthetic Black-Scholes fallback — never 500s. */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const symbol = (q.get("symbol") ?? "SPY").trim().toUpperCase();
  if (!SYM.test(symbol)) return bad("invalid symbol");
  const e = q.get("expiry");
  if (e && !isDate(e)) return bad("expiry must be YYYY-MM-DD");
  let spot: number | null = null, vix: number | null = null;
  try {
    const rows = (await sql()`SELECT symbol, price FROM market_snapshots WHERE symbol IN (${symbol}, 'VIX', '^VIX')`) as Record<string, unknown>[];
    for (const r of rows ?? []) { const s = String(r.symbol).toUpperCase(); if (s === symbol) spot = num(r.price); else vix = num(r.price); }
  } catch { /* fallback without spot */ }
  try {
    return NextResponse.json(await loadOptionsChain(symbol, e, { spot, iv: defaultIv(vix) }));
  } catch {
    return NextResponse.json({ symbol, underlying_price: spot, expiry: e, expirations: [], calls: [], puts: [], source: "unavailable", updated_at: new Date().toISOString() });
  }
}
