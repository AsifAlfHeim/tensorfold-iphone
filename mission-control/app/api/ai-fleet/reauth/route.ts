import { NextResponse } from "next/server";
import { randomUUID } from "node:crypto";
import { sql } from "@/lib/db";
import { bad, guardRead, readAuthed, str } from "@/lib/http";
import { ensureAiFleetSchema } from "@/lib/migrate";
import { defaultReauthSupport } from "@/lib/aiFleet";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureAiFleetSchema();
  const id = new URL(req.url).searchParams.get("id");
  const db = sql();
  if (id) {
    const rows = (await db`SELECT * FROM ai_fleet_reauth_sessions WHERE id = ${id}`) as unknown[];
    return rows.length ? NextResponse.json({ ok: true, session: rows[0] }) : NextResponse.json({ ok: false, error: "not found" }, { status: 404 });
  }
  const sessions = await db`SELECT * FROM ai_fleet_reauth_sessions WHERE status IN ('pending','awaiting_user','unsupported_manual')
    AND (expires_at IS NULL OR expires_at > now()) ORDER BY requested_at DESC LIMIT 20`;
  return NextResponse.json({ ok: true, sessions });
}

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const account = str(r.body.account_id);
  if (!account || !/^[a-z0-9_-]{1,64}$/i.test(account)) return bad("account_id required");
  await ensureAiFleetSchema();
  const sup = defaultReauthSupport(account);
  const id = randomUUID();
  const status = sup.supported ? "pending" : "unsupported_manual";
  const url = sup.supported ? null : sup.verification_url;
  const instructions = sup.supported ? `${sup.instructions} Waiting for Studio collector pickup…` : sup.instructions;
  const expires = new Date(Date.now() + 15 * 60000).toISOString();
  const rows = (await sql()`INSERT INTO ai_fleet_reauth_sessions (id, account_id, status, verification_url, instructions, expires_at)
    VALUES (${id}, ${account}, ${status}, ${url}, ${instructions}, ${sup.supported ? expires : null}) RETURNING *`) as unknown[];
  return NextResponse.json({ ok: true, session: rows[0] });
}
