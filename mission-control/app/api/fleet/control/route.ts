import { NextResponse } from "next/server";
import { validateControl } from "@/lib/fleetManager";
import { controlLane } from "@/lib/fleetStore";
import { bad, readAuthed } from "@/lib/http";

export const dynamic = "force-dynamic";
const HTTP_STATUS: Record<string, number> = { disabled: 403, unconfigured: 503, unsupported: 501, rejected: 502, unreachable: 504 };

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const v = validateControl(r.body);
  if (!v.ok) return bad(v.error);
  const out = await controlLane(v.value);
  return NextResponse.json(out, { status: out.ok ? 200 : HTTP_STATUS[out.status] ?? 502 });
}
