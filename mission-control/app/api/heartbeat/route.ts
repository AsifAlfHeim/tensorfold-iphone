import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { CHAIN, computeFailover, type MachineId } from "@/lib/failover";
import { bad, guardRead, num, readIngest, str, ts } from "@/lib/http";

export const dynamic = "force-dynamic";

export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const id = str(b.machine_id) as MachineId | null;
  if (!id || !CHAIN.includes(id)) return bad("machine_id must be studio|rogster|proled");
  const db = sql();
  await db`
    INSERT INTO machine_heartbeats (machine_id, priority, gaming_mode, is_leader, lease_holder, lease_expires_at,
      cpu_pct, gpu_pct, ram_pct, temp_c, meta, last_seen)
    VALUES (${id}, ${CHAIN.indexOf(id) + 1}, ${b.gaming_mode === true}, ${b.is_leader === true},
      ${str(b.lease_holder)}, ${ts(b.lease_expires_at)}, ${num(b.cpu_pct)}, ${num(b.gpu_pct)},
      ${num(b.ram_pct)}, ${num(b.temp_c)}, ${JSON.stringify(b.meta ?? {})}::jsonb, now())
    ON CONFLICT (machine_id) DO UPDATE SET gaming_mode = EXCLUDED.gaming_mode, is_leader = EXCLUDED.is_leader,
      lease_holder = EXCLUDED.lease_holder, lease_expires_at = EXCLUDED.lease_expires_at,
      cpu_pct = EXCLUDED.cpu_pct, gpu_pct = EXCLUDED.gpu_pct, ram_pct = EXCLUDED.ram_pct,
      temp_c = EXCLUDED.temp_c, meta = EXCLUDED.meta, last_seen = now()`;
  const rows = (await db`SELECT machine_id, gaming_mode, last_seen FROM machine_heartbeats`) as never[];
  return NextResponse.json({ ok: true, failover: computeFailover(rows) });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const rows = (await sql()`SELECT * FROM machine_heartbeats ORDER BY priority`) as never[];
  return NextResponse.json({ machines: rows, failover: computeFailover(rows) });
}
