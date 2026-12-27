import { NextResponse } from "next/server";
import { guardRead } from "@/lib/http";
import { ensurePortfolioHistorySchema, ensurePortfolioSchema, ensureShadowClean } from "@/lib/migrate";
import { loadScorecard } from "@/lib/scorecard";

export const dynamic = "force-dynamic";

/** Strategy Scorecard + Live Playbook vs Parked Shadow (SPY & QQQ). Same read guard as /api/portfolio. */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await Promise.all([ensurePortfolioSchema(), ensurePortfolioHistorySchema(), ensureShadowClean()]);
  return NextResponse.json(await loadScorecard());
}
