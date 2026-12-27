import { NextResponse } from "next/server";
import { guardRead } from "@/lib/http";
import { loadCalendar } from "@/lib/calendar";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const raw = q.get("days");
  const days = raw === null || raw === "" || !Number.isFinite(Number(raw)) ? 30 : Number(raw);
  return NextResponse.json(await loadCalendar({ days, type: q.get("type") ?? "all" }));
}
