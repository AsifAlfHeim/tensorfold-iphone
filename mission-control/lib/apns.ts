import crypto from "node:crypto";
import http2 from "node:http2";
import { sql } from "./db";

export type ApnsEnvironment = "production" | "sandbox";

export type ApnsAlertInput = {
  title: string;
  body: string;
  badge?: number;
  sound?: string;
  data?: Record<string, unknown>;
};

export type ApnsSendResult = {
  configured: boolean;
  sent: number;
  failed: number;
  devices: number;
  pruned: number;
  error?: string;
  errors?: string[];
};

type CachedJwt = { token: string; key: string; expiresAt: number };
let jwtCache: CachedJwt | null = null;

const APNS_HOSTS: Record<ApnsEnvironment, string> = {
  production: "https://api.push.apple.com",
  sandbox: "https://api.sandbox.push.apple.com",
};

const DEFAULT_BUNDLE_ID = "com.asifalfheim.tensorfold";

/** Normalizes PEM keys pasted into env vars (literal \\n, flattened spaces, quotes, or raw base64). */
export function normalizeP8(raw: string): string {
  let s = raw.trim();
  if (
    s.length >= 2 &&
    ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'")))
  ) {
    s = s.slice(1, -1).trim();
  }

  s = s.replace(/\\n/g, "\n").replace(/\r\n/g, "\n").replace(/\r/g, "\n");

  const begin = s.match(/-----BEGIN ([A-Z0-9 ]*PRIVATE KEY)-----/);
  let label = "PRIVATE KEY";
  let body = s;
  if (begin && begin.index !== undefined) {
    const captured = begin[1].trim();
    if (captured === "EC PRIVATE KEY") label = "EC PRIVATE KEY";
    const afterBegin = begin.index + begin[0].length;
    const rest = s.slice(afterBegin);
    const endMatch = rest.match(/-----END [A-Z0-9 ]*PRIVATE KEY-----/);
    body = endMatch && endMatch.index !== undefined ? rest.slice(0, endMatch.index) : rest;
  }

  const b64 = body.replace(/\s+/g, "");
  const lines: string[] = [];
  for (let i = 0; i < b64.length; i += 64) {
    lines.push(b64.slice(i, i + 64));
  }
  return `-----BEGIN ${label}-----\n${lines.join("\n")}\n-----END ${label}-----\n`;
}

export function isValidDeviceToken(token: string): boolean {
  return /^[0-9a-fA-F]{64,200}$/.test(token.trim());
}

/** Signs an APNs ES256 provider JWT using Node built-in crypto (zero external deps). */
export function signApnsJwt(keyP8: string, keyId: string, teamId: string, nowSec = Math.floor(Date.now() / 1000)): string {
  const b64url = (obj: unknown) => Buffer.from(JSON.stringify(obj)).toString("base64url");
  const header = b64url({ alg: "ES256", kid: keyId });
  const payload = b64url({ iss: teamId, iat: nowSec });
  const unsigned = `${header}.${payload}`;
  const sig = crypto
    .sign("sha256", Buffer.from(unsigned), { key: normalizeP8(keyP8), dsaEncoding: "ieee-p1363" })
    .toString("base64url");
  return `${unsigned}.${sig}`;
}

function getCachedJwt(keyP8: string, keyId: string, teamId: string): string {
  const now = Math.floor(Date.now() / 1000);
  const cacheKey = `${teamId}:${keyId}`;
  if (jwtCache && jwtCache.key === cacheKey && jwtCache.expiresAt > now) {
    return jwtCache.token;
  }
  const token = signApnsJwt(keyP8, keyId, teamId, now);
  // Apple allows APNs tokens up to 60 minutes; refresh every 45 minutes.
  jwtCache = { token, key: cacheKey, expiresAt: now + 45 * 60 };
  return token;
}

export function buildApnsPayload(input: ApnsAlertInput): string {
  const aps: Record<string, unknown> = {
    alert: { title: input.title, body: input.body },
    sound: input.sound ?? "default",
  };
  if (typeof input.badge === "number") aps.badge = input.badge;
  return JSON.stringify({ ...(input.data ?? {}), aps });
}

export type SingleApnsResult = {
  ok: boolean;
  status: number;
  reason?: string;
  stale: boolean;
};

export async function sendOneApns(opts: {
  deviceToken: string;
  environment: ApnsEnvironment;
  bundleId: string;
  payload: string;
  jwt: string;
  timeoutMs?: number;
}): Promise<SingleApnsResult> {
  const host = APNS_HOSTS[opts.environment] ?? APNS_HOSTS.production;
  const timeoutMs = opts.timeoutMs ?? 8000;

  return new Promise<SingleApnsResult>((resolve) => {
    let settled = false;
    const finish = (res: SingleApnsResult) => {
      if (settled) return;
      settled = true;
      try { client.close(); } catch { /* ignore */ }
      resolve(res);
    };

    const client = http2.connect(host);
    const timer = setTimeout(() => {
      finish({ ok: false, status: 0, reason: "timeout", stale: false });
    }, timeoutMs);

    client.on("error", (err) => {
      clearTimeout(timer);
      finish({ ok: false, status: 0, reason: err.message, stale: false });
    });

    const req = client.request({
      ":method": "POST",
      ":path": `/3/device/${opts.deviceToken}`,
      authorization: `bearer ${opts.jwt}`,
      "apns-topic": opts.bundleId,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    });

    let status = 0;
    const chunks: Buffer[] = [];

    req.on("response", (headers) => {
      status = Number(headers[":status"] ?? 0);
    });
    req.on("data", (chunk: Buffer) => chunks.push(chunk));
    req.on("error", (err) => {
      clearTimeout(timer);
      finish({ ok: false, status, reason: err.message, stale: false });
    });
    req.on("end", () => {
      clearTimeout(timer);
      let reason: string | undefined;
      if (chunks.length) {
        try {
          const parsed = JSON.parse(Buffer.concat(chunks).toString("utf8")) as { reason?: string };
          reason = parsed.reason;
        } catch { /* ignore non-JSON body */ }
      }
      const stale = status === 410 || reason === "BadDeviceToken" || reason === "Unregistered";
      finish({ ok: status === 200, status, reason, stale });
    });

    req.end(opts.payload);
  });
}

export function isApnsConfigured(env: Record<string, string | undefined> = process.env): boolean {
  return Boolean(env.APNS_KEY_P8?.trim() && env.APNS_KEY_ID?.trim() && env.APNS_TEAM_ID?.trim());
}

/** Sends a native APNs alert to all registered devices in apns_devices and prunes stale tokens. */
export async function sendApnsAlert(input: ApnsAlertInput, env: Record<string, string | undefined> = process.env): Promise<ApnsSendResult> {
  const keyP8 = env.APNS_KEY_P8?.trim();
  const keyId = env.APNS_KEY_ID?.trim();
  const teamId = env.APNS_TEAM_ID?.trim();
  const defaultBundle = env.APNS_BUNDLE_ID?.trim() || DEFAULT_BUNDLE_ID;

  if (!keyP8 || !keyId || !teamId) {
    return {
      configured: false,
      sent: 0,
      failed: 0,
      devices: 0,
      pruned: 0,
      error: "APNs not configured (missing APNS_KEY_P8, APNS_KEY_ID, or APNS_TEAM_ID)",
    };
  }

  const db = sql();
  const rows = (await db`SELECT device_token, environment, bundle_id FROM apns_devices`) as {
    device_token: string;
    environment: ApnsEnvironment;
    bundle_id: string;
  }[];

  if (!rows.length) {
    return { configured: true, sent: 0, failed: 0, devices: 0, pruned: 0 };
  }

  let jwt: string;
  try {
    jwt = getCachedJwt(keyP8, keyId, teamId);
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return {
      configured: true,
      sent: 0,
      failed: rows.length,
      devices: rows.length,
      pruned: 0,
      error: message,
    };
  }
  const payload = buildApnsPayload(input);

  const results = await Promise.all(
    rows.map(async (row) => ({
      token: row.device_token,
      res: await sendOneApns({
        deviceToken: row.device_token,
        environment: row.environment === "sandbox" ? "sandbox" : "production",
        bundleId: row.bundle_id || defaultBundle,
        payload,
        jwt,
      }),
    }))
  );

  let sent = 0;
  let failed = 0;
  const staleTokens: string[] = [];
  const errors: string[] = [];

  for (const item of results) {
    if (item.res.ok) {
      sent += 1;
    } else {
      failed += 1;
      if (item.res.stale) staleTokens.push(item.token);
      errors.push(`${item.token.slice(0, 8)}…: HTTP ${item.res.status}${item.res.reason ? ` (${item.res.reason})` : ""}`);
    }
  }

  let pruned = 0;
  for (const token of staleTokens) {
    await db`DELETE FROM apns_devices WHERE device_token = ${token}`;
    pruned += 1;
  }

  return {
    configured: true,
    sent,
    failed,
    devices: rows.length,
    pruned,
    ...(errors.length ? { errors } : {}),
  };
}
