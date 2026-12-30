import { createHmac, timingSafeEqual } from "node:crypto";

export const SESSION_COOKIE = "mc_session";
const SESSION_TTL_S = 60 * 60 * 24 * 7;
const SIG_TOLERANCE_S = 300;

export function safeEqual(a: string, b: string): boolean {
  const ba = Buffer.from(a);
  const bb = Buffer.from(b);
  return ba.length === bb.length && timingSafeEqual(ba, bb);
}

export const hmacHex = (secret: string, data: string) =>
  createHmac("sha256", secret).update(data).digest("hex");

/** Stripe-style header: `t=<unix>,v1=<hex>`; signed payload is `${t}.${body}`. */
export function parseSignatureHeader(h: string): { t: number; v1: string[] } | null {
  let t = NaN;
  const v1: string[] = [];
  for (const part of h.split(",")) {
    const [k, v] = part.trim().split("=");
    if (k === "t") t = Number(v);
    else if (k === "v1" && v) v1.push(v);
  }
  return Number.isFinite(t) && v1.length ? { t, v1 } : null;
}

export function signBody(secret: string, body: string, t = Math.floor(Date.now() / 1000)) {
  return `t=${t},v1=${hmacHex(secret, `${t}.${body}`)}`;
}

export function verifySignature(
  secret: string, header: string, body: string, nowS = Math.floor(Date.now() / 1000),
): boolean {
  const p = parseSignatureHeader(header);
  if (!p || Math.abs(nowS - p.t) > SIG_TOLERANCE_S) return false;
  const expected = hmacHex(secret, `${p.t}.${body}`);
  return p.v1.some((v) => safeEqual(v, expected));
}

export function bearerOf(header: string | null): string | null {
  const m = header?.match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : null;
}

function sessionSecret() {
  return process.env.SESSION_SECRET ?? "";
}

export function makeSession(nowS = Math.floor(Date.now() / 1000)): string {
  const exp = nowS + SESSION_TTL_S;
  return `${exp}.${hmacHex(sessionSecret(), `session:${exp}`)}`;
}

export function verifySession(token: string | undefined, nowS = Math.floor(Date.now() / 1000)): boolean {
  if (!token || !sessionSecret()) return false;
  const [exp, sig] = token.split(".");
  const expNum = Number(exp);
  if (!exp || !sig || !Number.isFinite(expNum) || expNum < nowS) return false;
  return safeEqual(sig, hmacHex(sessionSecret(), `session:${exp}`));
}

export function cookieOf(req: Request, name: string): string | undefined {
  const c = req.headers.get("cookie") ?? "";
  for (const part of c.split(";")) {
    const [k, ...v] = part.trim().split("=");
    if (k === name) return v.join("=");
  }
}

/**
 * Authorizes a request. Accepts (any one):
 *  - Authorization: Bearer <INGEST_API_KEY>
 *  - X-Signature: t=<unix>,v1=<hmac> signed with INGEST_HMAC_SECRET
 *  - a valid dashboard session cookie
 * `ingest` = true restricts to machine credentials (no session cookie).
 */
export function authorize(req: Request, rawBody = "", opts: { ingest?: boolean } = {}): boolean {
  const key = process.env.INGEST_API_KEY;
  const bearer = bearerOf(req.headers.get("authorization"));
  if (key && bearer && safeEqual(bearer, key)) return true;

  const secret = process.env.INGEST_HMAC_SECRET;
  const sig = req.headers.get("x-signature");
  if (secret && sig && verifySignature(secret, sig, rawBody)) return true;

  if (!opts.ingest && verifySession(cookieOf(req, SESSION_COOKIE))) return true;
  return false;
}
