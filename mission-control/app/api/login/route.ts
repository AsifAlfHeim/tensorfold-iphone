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

export function resetLoginRateLimits() {
  ipAttempts.clear();
  globalAttempts = [];
}

export async function POST(req: Request) {
  const now = Date.now();
  const ip = clientIp(req);
  globalAttempts = prune(globalAttempts, now);
  // Forget idle clients, so this map cannot grow with every address that reaches a public endpoint.
  for (const [key, list] of ipAttempts) if (!prune(list, now).length) ipAttempts.delete(key);
  const recentIp = prune(ipAttempts.get(ip) ?? [], now);
  if (recentIp.length >= MAX_PER_IP || globalAttempts.length >= MAX_GLOBAL) {
    return NextResponse.json({ error: "Too many login attempts. Try again in a minute." }, { status: 429, headers: { "retry-after": "60" } });
  }
  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return NextResponse.json({ error: "Invalid form submission" }, { status: 400 });
  }
  const pw = String(form.get("password") ?? "");
  const expected = process.env.DASHBOARD_PASSWORD;
  const url = new URL("/", req.url);
  if (!expected || !process.env.SESSION_SECRET || !safeEqual(pw, expected)) {
    recentIp.push(now);
    ipAttempts.set(ip, recentIp);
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
