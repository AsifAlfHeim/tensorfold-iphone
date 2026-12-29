import { NextResponse } from "next/server";
import { loadFleetSettings, saveFleetSettings } from "@/lib/fleetStore";
import { bad, guardRead, readAuthed } from "@/lib/http";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  return NextResponse.json({ settings: await loadFleetSettings() });
}

/** Partial update. Tokens are env-only and are never accepted or returned here. */
export async function PUT(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const saved = await saveFleetSettings(r.body);
  return saved.ok ? NextResponse.json({ ok: true, settings: saved.value }) : bad(saved.error);
}
