import { NextResponse } from "next/server";
import { authorize } from "@/lib/auth";
import { forwardToGrok } from "@/lib/forward";
import { unauthorized } from "@/lib/http";

export const dynamic = "force-dynamic";

/** Sends `{ "event_type": "test" }` to the Grok Bot webhook (Bearer and/or t=,v1= signature). */
export async function POST(req: Request) {
  if (!authorize(req, await req.text())) return unauthorized();
  const result = await forwardToGrok("test");
  return NextResponse.json(result, { status: result.ok ? 200 : 502 });
}
