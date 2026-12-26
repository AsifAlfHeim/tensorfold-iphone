import { NextResponse } from "next/server";
import { sendApnsAlert } from "@/lib/apns";
import { authorize } from "@/lib/auth";
import { forwardToGrok } from "@/lib/forward";
import { unauthorized } from "@/lib/http";

export const dynamic = "force-dynamic";

/** Sends `{ "event_type": "test" }` to the Grok Bot webhook AND a native APNs push to registered iOS devices. */
export async function POST(req: Request) {
  if (!authorize(req, await req.text())) return unauthorized();

  const [webhook, apns] = await Promise.all([
    forwardToGrok("test"),
    sendApnsAlert({
      title: "Alena Mission Control",
      body: "Test alert — native iOS push delivery is working.",
      sound: "default",
      data: { event_type: "test" },
    }),
  ]);

  const ok = webhook.ok || apns.sent > 0;
  const parts: string[] = [];
  if (apns.sent > 0) {
    parts.push(`APNs pushed to ${apns.sent}/${apns.devices} device${apns.devices === 1 ? "" : "s"}`);
  } else if (!apns.configured) {
    parts.push("APNs key pending in Vercel");
  } else if (apns.devices === 0) {
    parts.push("no iOS devices registered yet");
  } else {
    parts.push(`APNs failed (${apns.failed}/${apns.devices})`);
  }
  parts.push(webhook.ok ? "webhook OK" : `webhook HTTP ${webhook.status ?? "error"}`);

  return NextResponse.json(
    {
      ok,
      delivered: ok,
      message: parts.join(" · "),
      sentAt: new Date().toISOString(),
      webhook,
      apns: {
        configured: apns.configured,
        sent: apns.sent,
        failed: apns.failed,
        devices: apns.devices,
        pruned: apns.pruned,
        ...(apns.error ? { error: apns.error } : {}),
        ...(apns.errors ? { errors: apns.errors } : {}),
      },
    },
    { status: ok ? 200 : 502 }
  );
}
