import { NextResponse } from "next/server";
import { bad, guardRead } from "@/lib/http";
import { loadBlotter, parseBlotterQuery } from "@/lib/blotter";
import { ensureCashflowsSchema } from "@/lib/migrate";

export const dynamic = "force-dynamic";

/** GET /api/blotter?category=all|trades|signals|alerts|system&limit=60 */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = parseBlotterQuery(new URL(req.url));
  if (typeof q === "string") return bad(q);
  await ensureCashflowsSchema();
  return NextResponse.json(await loadBlotter(q.category, q.limit));
}
