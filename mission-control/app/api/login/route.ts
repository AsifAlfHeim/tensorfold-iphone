import { NextResponse } from "next/server";
import { SESSION_COOKIE, makeSession, safeEqual } from "@/lib/auth";

export async function POST(req: Request) {
  const form = await req.formData();
  const pw = String(form.get("password") ?? "");
  const expected = process.env.DASHBOARD_PASSWORD;
  const url = new URL("/", req.url);
  if (!expected || !process.env.SESSION_SECRET || !safeEqual(pw, expected))
    return NextResponse.redirect(new URL("/?err=1", req.url), 303);
  const res = NextResponse.redirect(url, 303);
  res.cookies.set(SESSION_COOKIE, makeSession(), {
    httpOnly: true, secure: true, sameSite: "lax", path: "/", maxAge: 60 * 60 * 24 * 7,
  });
  return res;
}
