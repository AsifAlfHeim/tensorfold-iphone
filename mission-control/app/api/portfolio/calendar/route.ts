import { NextResponse } from "next/server";
import { bad, guardRead } from "@/lib/http";
import { ensureBriefsSchema, ensureDecisionsSchema, ensurePortfolioSchema } from "@/lib/migrate";
import { currentMonthEt, loadPortfolioCalendar, MONTH_RE } from "@/lib/portfolioCalendar";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const month = new URL(req.url).searchParams.get("month") || currentMonthEt();
  if (!MONTH_RE.test(month)) return bad("month must be YYYY-MM");
  await Promise.all([ensurePortfolioSchema(), ensureDecisionsSchema(), ensureBriefsSchema()]);
  return NextResponse.json(await loadPortfolioCalendar(month));
}
