import { NextResponse } from "next/server";
import { SESSION_COOKIE, makeSession, safeEqual } from "@/lib/auth";

const WINDOW_MS = 60_000;
const MAX_PER_IP = 5;
const MAX_GLOBAL = 20;
const ipAttempts = new Map<string, number[]>();
let globalAttempts: number[] = [];

function prune(list: number[], now: number): number[] {
  const cutoff = now - WINDOW_MS;
  return list.filter((t) => t > cutoff);
}

function clientIp(req: Request): string {
  const xff = req.headers.get("x-forwarded-for");
  if (xff) return xff.split(",")[0].trim() || "unknown";
  return req.headers.get("x-real-ip")?.trim() || "unknown";
}

/** Checks and counts must share one synchronous step: anything awaited between them lets simultaneous requests through. */
function isLimited(ip: string, now: number): boolean {
  globalAttempts = prune(globalAttempts, now);
  // Forget idle clients, so this map cannot grow with every address that reaches a public endpoint.
  for (const [key, list] of ipAttempts) {
    const recent = prune(list, now);
    if (recent.length) ipAttempts.set(key, recent);
    else ipAttempts.delete(key);
  }
  return (ipAttempts.get(ip)?.length ?? 0) >= MAX_PER_IP || globalAttempts.length >= MAX_GLOBAL;
}

const tooMany = () =>
  NextResponse.json({ error: "Too many login attempts. Try again in a minute." }, { status: 429, headers: { "retry-after": "60" } });

export function resetLoginRateLimits() {
  ipAttempts.clear();
  globalAttempts = [];
}

export async function POST(req: Request) {
  const ip = clientIp(req);
  if (isLimited(ip, Date.now())) return tooMany();
  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return NextResponse.json({ error: "Invalid form submission" }, { status: 400 });
  }
  // Requests that arrived together all passed the first check. From here to the count below nothing is awaited.
  const now = Date.now();
  if (isLimited(ip, now)) return tooMany();
  const pw = String(form.get("password") ?? "");
  const expected = process.env.DASHBOARD_PASSWORD;
  const url = new URL("/", req.url);
  if (!expected || !process.env.SESSION_SECRET || !safeEqual(pw, expected)) {
    ipAttempts.set(ip, [...(ipAttempts.get(ip) ?? []), now]);
    globalAttempts.push(now);
    return NextResponse.redirect(new URL("/?err=1", req.url), 303);
  }
  ipAttempts.delete(ip);
  const res = NextResponse.redirect(url, 303);
  res.cookies.set(SESSION_COOKIE, makeSession(), {
    httpOnly: true, secure: true, sameSite: "lax", path: "/", maxAge: 60 * 60 * 24 * 7,
  });
  return res;
}
