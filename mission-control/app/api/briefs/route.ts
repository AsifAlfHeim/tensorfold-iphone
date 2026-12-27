import { NextResponse } from "next/server";
import { bad, guardRead, isDate, readIngest } from "@/lib/http";
import { isBriefType, loadBriefs, parseBriefBody, upsertBrief } from "@/lib/briefs";

export const dynamic = "force-dynamic";

/** GET ?date=YYYY-MM-DD&type=pre_market|post_close&limit=14 */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const date = q.get("date") || null, type = q.get("type") || null, limit = q.get("limit");
  if (date && !isDate(date)) return bad("date must be YYYY-MM-DD");
  if (type && !isBriefType(type)) return bad("type must be pre_market or post_close");
  return NextResponse.json(await loadBriefs({ date, type: type as never, limit: limit ? Number(limit) : 14 }));
}

/** Ingest (Bearer INGEST_API_KEY or HMAC). Upserts on (brief_date, type). */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const x = parseBriefBody(r.body);
  if (typeof x === "string") return bad(x);
  return NextResponse.json({ ok: true, brief: await upsertBrief(x) });
}
