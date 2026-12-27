import { NextResponse } from "next/server";
import { bad, guardRead, isDate, readAuthed, todayEt } from "@/lib/http";
import { applyControl, dispatchReroll, loadControl, parseControlBody } from "@/lib/control";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const date = new URL(req.url).searchParams.get("date") || todayEt();
  if (!isDate(date)) return bad("date must be YYYY-MM-DD");
  return NextResponse.json(await loadControl(date));
}

/** Partial update. Dashboard session cookie, Bearer INGEST_API_KEY, or HMAC. */
export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const p = parseControlBody(r.body);
  if (typeof p === "string") return bad(p);
  const control = await applyControl(p);
  const webhook_dispatched = p.reroll_plan ? await dispatchReroll(control) : false;
  return NextResponse.json({ ok: true, control, webhook_dispatched });
}
