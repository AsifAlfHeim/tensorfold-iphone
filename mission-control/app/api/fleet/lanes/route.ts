import { NextResponse } from "next/server";
import { filterLanes, resolveLanes } from "@/lib/fleetManager";
import { loadFleetTelemetry } from "@/lib/fleetStore";
import { guardRead } from "@/lib/http";

export const dynamic = "force-dynamic";

/** Optional filters: ?status= &machine= &engine= &q= */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const now = new Date(), p = new URL(req.url).searchParams;
  const lanes = filterLanes(resolveLanes(await loadFleetTelemetry(now), now),
    { status: p.get("status"), machine: p.get("machine"), engine: p.get("engine"), q: p.get("q") });
  return NextResponse.json({ lanes, generated_at: now.toISOString() });
}
