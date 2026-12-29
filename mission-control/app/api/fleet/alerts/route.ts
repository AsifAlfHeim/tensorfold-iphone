import { NextResponse } from "next/server";
import { buildFleetStatus, validateAlertAction } from "@/lib/fleetManager";
import { loadFleetTelemetry, saveAlertAction } from "@/lib/fleetStore";
import { bad, guardRead, readAuthed } from "@/lib/http";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const now = new Date();
  const { alerts, generated_at } = buildFleetStatus(await loadFleetTelemetry(now), now);
  return NextResponse.json({ alerts, generated_at });
}

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const v = validateAlertAction(r.body);
  if (!v.ok) return bad(v.error);
  return NextResponse.json({ ok: true, key: v.value.key, ...(await saveAlertAction(v.value.key, v.value.action)) });
}
