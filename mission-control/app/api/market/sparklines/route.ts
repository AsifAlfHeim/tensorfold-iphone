import { NextResponse } from "next/server";
import { bad, guardRead } from "@/lib/http";
import { ensureMarketBarsSchema } from "@/lib/migrate";
import { loadSparklines, parseSparkSymbols } from "@/lib/sparklines";

export const dynamic = "force-dynamic";

/** GET /api/market/sparklines?symbols=SPY,QQQ,NVDA (max 60, de-duplicated, 60s cache). */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const symbols = parseSparkSymbols(new URL(req.url).searchParams.get("symbols"));
  if (!symbols.length) return bad("symbols required, e.g. ?symbols=SPY,QQQ,NVDA");
  await ensureMarketBarsSchema().catch(() => {});
  return NextResponse.json({ sparklines: await loadSparklines(symbols) });
}
