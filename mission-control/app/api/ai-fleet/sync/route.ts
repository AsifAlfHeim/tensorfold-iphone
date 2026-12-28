import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { readAuthed, str } from "@/lib/http";
import { ensureAiFleetSchema } from "@/lib/migrate";
import { SYNC_COOLDOWN_SECONDS, computeSyncCooldownRemaining } from "@/lib/aiFleet";

export const dynamic = "force-dynamic";

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  await ensureAiFleetSchema();
  const db = sql();
  const last = (await db`SELECT requested_at FROM ai_fleet_sync_requests ORDER BY requested_at DESC LIMIT 1`) as Record<string, unknown>[];
  const lastAt = last[0]?.requested_at ? new Date(last[0].requested_at as string) : null;
  const cooldown_remaining_sec = computeSyncCooldownRemaining(lastAt, new Date());
  if (cooldown_remaining_sec > 0) return NextResponse.json({ ok: false, error: "Sync cooldown active", cooldown_remaining_sec }, { status: 429 });
  const rows = (await db`INSERT INTO ai_fleet_sync_requests (requested_by, status) VALUES (${str(r.body.requested_by) ?? "dashboard"}, 'pending')
    RETURNING id, requested_at`) as Record<string, unknown>[];
  return NextResponse.json({ ok: true, id: Number(rows[0].id), cooldown_remaining_sec: SYNC_COOLDOWN_SECONDS, requested_at: new Date(rows[0].requested_at as string).toISOString() });
}
