import { NextResponse } from "next/server";
import { bad, guardRead } from "@/lib/http";
import { safeRecord } from "@/lib/tickerHistory";
import { loadTickerDetail, tickerSymbol } from "@/lib/tickerDetail";

export const dynamic = "force-dynamic";

export async function GET(req: Request, ctx: { params: Promise<{ symbol: string }> }) {
  const denied = guardRead(req);
  if (denied) return denied;
  const symbol = tickerSymbol((await ctx.params).symbol);
  if (!symbol) return bad("symbol must be a ticker like NVDA or BRK.B");
  const detail = await loadTickerDetail(symbol);
  try {
    const price = Number((detail as any)?.quote?.price ?? (detail as any)?.price ?? (detail as any)?.stats?.price);
    await safeRecord([{ symbol, event_type: "viewed", source: "ticker", price: Number.isFinite(price) && price > 0 ? price : null }]);
  } catch { /* best effort */ }
  return NextResponse.json(detail);
}
