import { NextResponse } from "next/server";
import { REVIEW_ID_RE, validateReview } from "@/lib/fleetManager";
import { deleteReview, listReviews, saveReview } from "@/lib/fleetStore";
import { bad, guardRead, readAuthed } from "@/lib/http";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  return NextResponse.json({ reviews: await listReviews() });
}

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const v = validateReview(r.body);
  if (!v.ok) return bad(v.error);
  return NextResponse.json({ ok: true, review: await saveReview(v.value) });
}

export async function DELETE(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const id = new URL(req.url).searchParams.get("id") ?? "";
  if (!REVIEW_ID_RE.test(id)) return bad("id is required");
  const ok = await deleteReview(id);
  return NextResponse.json({ ok, id }, { status: ok ? 200 : 404 });
}
