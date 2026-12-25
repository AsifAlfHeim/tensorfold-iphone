import { signBody } from "./auth";

export const DEFAULT_GROK_WEBHOOK =
  "https://api2.cursor.sh/automations/webhook/df5e6604-dca6-5de3-8c3c-a6e33fb59a8d";

export type ForwardResult = { ok: boolean; status?: number; mode: "bearer" | "hmac" | "none"; error?: string };

/** Build headers + body for the Grok Bot webhook. Prefers Stripe-style HMAC, falls back to Bearer. */
export function buildForward(event_type: string, data?: unknown, env = process.env, t?: number) {
  const body = JSON.stringify(data === undefined ? { event_type } : { event_type, data });
  const headers: Record<string, string> = { "content-type": "application/json" };
  let mode: ForwardResult["mode"] = "none";
  if (env.GROK_WEBHOOK_SECRET) {
    headers["x-signature"] = signBody(env.GROK_WEBHOOK_SECRET, body, t);
    headers["stripe-signature"] = headers["x-signature"];
    mode = "hmac";
  }
  if (env.GROK_WEBHOOK_TOKEN) {
    headers.authorization = `Bearer ${env.GROK_WEBHOOK_TOKEN}`;
    if (mode === "none") mode = "bearer";
  }
  return { url: env.GROK_WEBHOOK_URL || DEFAULT_GROK_WEBHOOK, headers, body, mode };
}

export async function forwardToGrok(event_type: string, data?: unknown): Promise<ForwardResult> {
  const { url, headers, body, mode } = buildForward(event_type, data);
  try {
    const res = await fetch(url, { method: "POST", headers, body, signal: AbortSignal.timeout(8000) });
    return { ok: res.ok, status: res.status, mode };
  } catch (e) {
    return { ok: false, mode, error: e instanceof Error ? e.message : String(e) };
  }
}
