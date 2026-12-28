import { NextResponse } from "next/server";
import { bad, guardRead } from "@/lib/http";
import { ensureCashflowsSchema, ensurePortfolioHistorySchema, ensurePortfolioSchema } from "@/lib/migrate";
import { loadHistory, parseHistoryRange } from "@/lib/portfolioHistory";

export const dynamic = "force-dynamic";

/** GET /api/portfolio/history?range=1d|1w|1m|all */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const range = parseHistoryRange(new URL(req.url).searchParams.get("range"));
  if (!range) return bad("range must be 1d|1w|1m|all");
  await Promise.all([ensurePortfolioSchema(), ensurePortfolioHistorySchema(), ensureCashflowsSchema()]);
  return NextResponse.json(await loadHistory(range));
}
