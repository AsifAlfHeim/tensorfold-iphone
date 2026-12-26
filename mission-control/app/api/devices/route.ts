import { NextResponse } from "next/server";
import { isApnsConfigured, isValidDeviceToken } from "@/lib/apns";
import { authorize } from "@/lib/auth";
import { sql } from "@/lib/db";
import { bad, guardRead, isObj, str, unauthorized } from "@/lib/http";

export const dynamic = "force-dynamic";

const DEFAULT_BUNDLE_ID = "com.asifalfheim.tensorfold";

/** Upsert an iOS APNs device token into apns_devices. */
export async function POST(req: Request) {
  const raw = await req.text();
  if (!authorize(req, raw)) return unauthorized();

  let parsed: unknown;
  try {
    parsed = JSON.parse(raw || "{}");
  } catch {
    return bad("invalid JSON");
  }
  if (!isObj(parsed)) return bad("body must be a JSON object");

  const token = str(parsed.device_token)?.toLowerCase();
  if (!token || !isValidDeviceToken(token)) {
    return bad("valid hex device_token required");
  }

  const envRaw = str(parsed.environment)?.toLowerCase() ?? "production";
  if (envRaw !== "production" && envRaw !== "sandbox") {
    return bad("environment must be 'production' or 'sandbox'");
  }

  const bundleId = str(parsed.bundle_id) ?? process.env.APNS_BUNDLE_ID?.trim() ?? DEFAULT_BUNDLE_ID;
  const label = str(parsed.label);

  await sql()`
    INSERT INTO apns_devices (device_token, environment, bundle_id, label, updated_at)
    VALUES (${token}, ${envRaw}, ${bundleId}, ${label}, now())
    ON CONFLICT (device_token) DO UPDATE SET
      environment = EXCLUDED.environment,
      bundle_id = EXCLUDED.bundle_id,
      label = COALESCE(EXCLUDED.label, apns_devices.label),
      updated_at = now()
  `;

  return NextResponse.json({
    ok: true,
    registered: true,
    environment: envRaw,
    token_prefix: token.slice(0, 8),
  });
}

/** Returns count and non-sensitive metadata for registered APNs devices. */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;

  const rows = (await sql()`
    SELECT device_token, environment, bundle_id, label, updated_at
    FROM apns_devices
    ORDER BY updated_at DESC
  `) as {
    device_token: string;
    environment: string;
    bundle_id: string;
    label: string | null;
    updated_at: string;
  }[];

  return NextResponse.json({
    count: rows.length,
    configured: isApnsConfigured(),
    devices: rows.map((r) => ({
      token_prefix: r.device_token.slice(0, 8),
      environment: r.environment,
      bundle_id: r.bundle_id,
      label: r.label,
      updated_at: r.updated_at,
    })),
  });
}
