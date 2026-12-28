import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { guardRead } from "@/lib/http";
import { ensureAiFleetSchema } from "@/lib/migrate";
import { computeSystemHealth, toAccount } from "@/lib/aiFleet";

export const dynamic = "force-dynamic";
type R = Record<string, unknown>;

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureAiFleetSchema();
  const db = sql();
  const safe = async (q: Promise<unknown>) => { try { return (await q) as R[]; } catch { return [] as R[]; } };
  const [beats, snap, accs] = await Promise.all([
    safe(db`SELECT machine_id, last_seen, gaming_mode FROM machine_heartbeats`),
    safe(db`SELECT updated_at FROM portfolio_snapshots ORDER BY updated_at DESC LIMIT 1`),
    safe(db`SELECT * FROM ai_fleet_accounts`),
  ]);
  return NextResponse.json(computeSystemHealth({
    heartbeats: beats as never[], portfolioSyncedAt: (snap[0]?.updated_at as string) ?? null, aiAccounts: accs.map(toAccount), now: new Date(),
  }));
}
