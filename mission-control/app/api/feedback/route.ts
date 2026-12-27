import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { parseFeedbackCreate, TARGET_TYPES, toFeedback } from "@/lib/feedback";
import { bad, guardRead, readAuthed, str } from "@/lib/http";
import { ensureFeedbackSchema } from "@/lib/migrate";

export const dynamic = "force-dynamic";
type O = Record<string, unknown>;
// All handlers accept the dashboard session cookie OR Bearer INGEST_API_KEY / HMAC (authorize without ingest-only).

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureFeedbackSchema();
  const q = new URL(req.url).searchParams;
  const unread = q.get("unread") === "true" ? true : q.get("unread") === "false" ? false : null;
  const tt = q.get("target_type")?.toLowerCase() || null;
  if (tt && !(TARGET_TYPES as readonly string[]).includes(tt)) return bad("invalid target_type");
  const tid = q.get("target_id") || null;
  const db = sql();
  const [rows, cnt] = await Promise.all([
    db`SELECT * FROM trade_feedback WHERE (${unread}::boolean IS NULL OR unread = ${unread})
      AND (${tt}::text IS NULL OR target_type = ${tt}) AND (${tid}::text IS NULL OR target_id = ${tid})
      ORDER BY created_at DESC LIMIT 200` as Promise<O[]>,
    db`SELECT COUNT(*)::int AS n FROM trade_feedback WHERE unread = true` as Promise<O[]>,
  ]);
  return NextResponse.json({ feedback: (rows ?? []).map(toFeedback), unread_count: Number(cnt?.[0]?.n ?? 0) });
}

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const p = parseFeedbackCreate(r.body);
  if (!p.ok) return bad(p.error);
  await ensureFeedbackSchema();
  const v = p.value;
  const rows = (await sql()`INSERT INTO trade_feedback (id, target_type, target_id, symbol, reaction, note)
    VALUES (${v.id}, ${v.target_type}, ${v.target_id}, ${v.symbol}, ${v.reaction}, ${v.note}) RETURNING *`) as O[];
  const item = toFeedback(rows?.[0] ?? { ...v, unread: true, read_at: null, created_at: new Date().toISOString() });
  return NextResponse.json({ ok: true, item });
}

export async function PATCH(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const b = r.body;
  await ensureFeedbackSchema();
  const db = sql();
  if (b.mark_all_read === true) {
    const rows = (await db`UPDATE trade_feedback SET unread = false, read_at = now() WHERE unread = true RETURNING id`) as O[];
    return NextResponse.json({ ok: true, updated: rows?.length ?? 0 });
  }
  const id = str(b.id);
  if (!id) return bad("id or mark_all_read required");
  if (typeof b.unread !== "boolean") return bad("unread must be boolean");
  const rows = (await db`UPDATE trade_feedback SET unread = ${b.unread}, read_at = CASE WHEN ${b.unread} THEN NULL ELSE now() END
    WHERE id = ${id} RETURNING id`) as O[];
  return NextResponse.json({ ok: true, updated: rows?.length ?? 0 });
}
