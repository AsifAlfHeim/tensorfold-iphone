import { NextResponse } from "next/server";
import { resolveLaneFeed, resolveLanes } from "@/lib/fleetManager";
import { loadFleetTelemetry } from "@/lib/fleetStore";
import { guardRead } from "@/lib/http";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const now = new Date(), t = await loadFleetTelemetry(now);
  return NextResponse.json({ ...resolveLaneFeed(t, resolveLanes(t, now)), generated_at: now.toISOString() });
}
