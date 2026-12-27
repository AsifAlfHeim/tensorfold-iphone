import { NextResponse } from "next/server";
import { sendApnsAlert, type ApnsSendResult } from "@/lib/apns";
import { forwardToGrok } from "@/lib/forward";
import { shouldForwardToGrok } from "@/lib/marketHours";
import { num, readIngest, str } from "@/lib/http";

export const dynamic = "force-dynamic";

/** Machine-authenticated alert relay: forwards to the Grok webhook and pushes native APNs. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const body = r.body;
  const event_type = str(body.event_type);
  if (!event_type) return NextResponse.json({ error: "event_type required" }, { status: 400 });

  const gate = shouldForwardToGrok(event_type);
  const webhook = gate.allowed
    ? await forwardToGrok(event_type, body)
    : { ok: true, skipped: true, reason: gate.reason, mode: "none" as const };

  const symbol = str(body.symbol)?.toUpperCase() ?? null;
  const price = num(body.price);
  const reason = str(body.reason) ?? str(body.message) ?? str(body.headline);
  const label = event_type.replace(/_/g, " ");
  const title = `Alena ${label}${symbol ? `: ${symbol}` : ""}`;
  const parts = [symbol, price !== null ? `@ ${price}` : null, reason ? `- ${reason}` : null].filter(Boolean);
  const pushBody = parts.length ? `${label}: ${parts.join(" ")}` : `${label} alert`;

  let apns: ApnsSendResult;
  try {
    apns = await sendApnsAlert({
      title, body: pushBody, sound: "default",
      data: { event_type, symbol, price },
    });
  } catch (e) {
    apns = { configured: false, sent: 0, failed: 0, devices: 0, pruned: 0, error: e instanceof Error ? e.message : String(e) };
  }

  if (!gate.allowed)
    return NextResponse.json({ ok: true, forwarded: false, gated: true, gate_reason: gate.reason, webhook, apns });
  return NextResponse.json(
    { ok: webhook.ok || apns.sent > 0, forwarded: webhook.ok, gated: false, gate_reason: gate.reason, webhook, apns },
    { status: webhook.ok ? 200 : 502 },
  );
}
