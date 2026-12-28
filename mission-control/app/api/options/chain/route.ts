import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { bad, guardRead, isDate, num } from "@/lib/http";
import { loadOptionsChain, unavailableChain } from "@/lib/optionsChain";
import { ensureMarketBarsSchema } from "@/lib/migrate";
import { lastCloses } from "@/lib/underlyingPrice";
import { defaultIv } from "@/lib/optionsPayoff";

export const dynamic = "force-dynamic";
const SYM = /^[A-Z][A-Z0-9.\-]{0,9}$/;

/** Live chain (Yahoo, 60s cache per symbol|expiry). On upstream failure returns `status` + `error` with a labelled estimate or empty lists; never 500s. */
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
    await ensureMarketBarsSchema();
    const rows = (await sql()`SELECT symbol, price FROM market_snapshots WHERE symbol IN (${symbol}, 'VIX', '^VIX')`) as Record<string, unknown>[];
    for (const r of rows ?? []) { const s = String(r.symbol).toUpperCase(); if (s === symbol) spot = num(r.price); else vix = num(r.price); }
    if (spot === null || spot <= 0) spot = (await lastCloses([symbol])).get(symbol)?.price ?? null;
  } catch { /* fallback without spot */ }
  try {
    return NextResponse.json(await loadOptionsChain(symbol, e, { spot, iv: defaultIv(vix) }));
  } catch {
    return NextResponse.json({ ...unavailableChain(symbol, e, { code: "internal", message: "Chain temporarily unavailable", retryable: true }, { underlying_price: spot }), note: "Options chain temporarily unavailable. Retrying shortly." });
  }
}
