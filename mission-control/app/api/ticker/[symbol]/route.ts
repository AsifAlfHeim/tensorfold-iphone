import { NextResponse } from "next/server";
import { bad, guardRead } from "@/lib/http";
import { loadTickerDetail, tickerSymbol } from "@/lib/tickerDetail";

export const dynamic = "force-dynamic";

export async function GET(req: Request, ctx: { params: Promise<{ symbol: string }> }) {
  const denied = guardRead(req);
  if (denied) return denied;
  const symbol = tickerSymbol((await ctx.params).symbol);
  if (!symbol) return bad("symbol must be a ticker like NVDA or BRK.B");
  return NextResponse.json(await loadTickerDetail(symbol));
}
