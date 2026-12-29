import { NextResponse } from "next/server";
import { buildFleetStatus } from "@/lib/fleetManager";
import { loadFleetTelemetry } from "@/lib/fleetStore";
import { guardRead } from "@/lib/http";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const now = new Date();
  return NextResponse.json(buildFleetStatus(await loadFleetTelemetry(now), now));
}
