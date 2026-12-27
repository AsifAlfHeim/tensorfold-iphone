import { NextResponse } from "next/server";
import { authorize } from "./auth";

export const unauthorized = () => NextResponse.json({ error: "unauthorized" }, { status: 401 });
export const bad = (msg: string) => NextResponse.json({ error: msg }, { status: 400 });

export const isObj = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);

/** Reads raw body once, authorizes, and parses JSON. Returns a Response on failure. */
export async function readIngest(req: Request): Promise<{ body: Record<string, unknown> } | Response> {
  const raw = await req.text();
  if (!authorize(req, raw, { ingest: true })) return unauthorized();
  try {
    const body = JSON.parse(raw || "{}");
    return isObj(body) ? { body } : bad("body must be a JSON object");
  } catch {
    return bad("invalid JSON");
  }
}

export const guardRead = (req: Request) => (authorize(req) ? null : unauthorized());

export const num = (v: unknown): number | null => {
  if (v === null || v === undefined || v === "") return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
};
/** ISO/Postgres timestamp string, or null when missing or unparsable (never let Postgres throw on a bad cast). */
export const ts = (v: unknown): string | null => {
  const s = str(v);
  if (!s) return null;
  const ms = Date.parse(s);
  return Number.isFinite(ms) ? new Date(ms).toISOString() : null;
};
export const str = (v: unknown): string | null => (typeof v === "string" && v.trim() ? v.trim() : null);

/** Reads raw body once, authorizes (session cookie allowed), and parses optional JSON. */
export async function readAuthed(req: Request): Promise<{ body: Record<string, unknown> } | Response> {
  const raw = await req.text();
  if (!authorize(req, raw)) return unauthorized();
  if (!raw.trim()) return { body: {} };
  try {
    const body = JSON.parse(raw);
    return isObj(body) ? { body } : bad("body must be a JSON object");
  } catch {
    return bad("invalid JSON");
  }
}

/** Today's date in America/New_York as YYYY-MM-DD. */
export const todayEt = (now = new Date()) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit" }).format(now);
export const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
export const isDate = (v: unknown): v is string => typeof v === "string" && DATE_RE.test(v) && Number.isFinite(Date.parse(`${v}T00:00:00Z`));
