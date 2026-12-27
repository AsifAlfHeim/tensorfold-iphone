import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { CHAIN, computeFailover, type MachineId } from "@/lib/failover";
import { bad, guardRead, isObj, num, readIngest, str, ts } from "@/lib/http";
import { ensureTelemetrySchema } from "@/lib/migrate";
import { THERMAL_STATES } from "@/lib/queries";

export const dynamic = "force-dynamic";

const NUM_KEYS = ["cpu_pct", "gpu_pct", "ram_pct", "temp_c", "uptime_seconds", "battery_pct", "ram_used_gb", "ram_total_gb"] as const;

/** Pulls telemetry (temp_c stays null when unreadable; never coerced to 0) from top-level body, falling back to body.meta. */
export function readTelemetry(b: Record<string, unknown>) {
  const meta = isObj(b.meta) ? b.meta : {};
  const pick = (k: string) => (b[k] !== undefined && b[k] !== null ? b[k] : meta[k]);
  const t: Record<string, number | string | null> = {};
  for (const k of NUM_KEYS) t[k] = num(pick(k));
  if (t.uptime_seconds !== null) t.uptime_seconds = Math.round(t.uptime_seconds as number);
  t.power_state = str(pick("power_state"));
  const th = str(pick("thermal_state"))?.toLowerCase() ?? null;
  t.thermal_state = th && (THERMAL_STATES as readonly string[]).includes(th) ? th : null;
  return { telemetry: t, meta };
}

export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const id = str(b.machine_id) as MachineId | null;
  if (!id || !CHAIN.includes(id)) return bad("machine_id must be studio|rogster|proled");
  await ensureTelemetrySchema();
  const { telemetry: t, meta } = readTelemetry(b);
  const mergedMeta: Record<string, unknown> = { ...meta, ...Object.fromEntries(Object.entries(t).filter(([, v]) => v !== null)) };
  if (t.thermal_state === null) delete mergedMeta.thermal_state; // drop invalid enum values from raw meta
  const db = sql();
  await db`
    INSERT INTO machine_heartbeats (machine_id, priority, gaming_mode, is_leader, lease_holder, lease_expires_at,
      cpu_pct, gpu_pct, ram_pct, temp_c, meta, uptime_seconds, power_state, battery_pct, ram_used_gb, ram_total_gb, last_seen)
    VALUES (${id}, ${CHAIN.indexOf(id) + 1}, ${b.gaming_mode === true}, ${b.is_leader === true},
      ${str(b.lease_holder)}, ${ts(b.lease_expires_at)}, ${t.cpu_pct}, ${t.gpu_pct},
      ${t.ram_pct}, ${t.temp_c}, ${JSON.stringify(mergedMeta)}::jsonb, ${t.uptime_seconds}, ${t.power_state},
      ${t.battery_pct}, ${t.ram_used_gb}, ${t.ram_total_gb}, now())
    ON CONFLICT (machine_id) DO UPDATE SET gaming_mode = EXCLUDED.gaming_mode, is_leader = EXCLUDED.is_leader,
      lease_holder = EXCLUDED.lease_holder, lease_expires_at = EXCLUDED.lease_expires_at,
      cpu_pct = EXCLUDED.cpu_pct, gpu_pct = EXCLUDED.gpu_pct, ram_pct = EXCLUDED.ram_pct,
      temp_c = EXCLUDED.temp_c, meta = EXCLUDED.meta, uptime_seconds = EXCLUDED.uptime_seconds,
      power_state = EXCLUDED.power_state, battery_pct = EXCLUDED.battery_pct,
      ram_used_gb = EXCLUDED.ram_used_gb, ram_total_gb = EXCLUDED.ram_total_gb, last_seen = now()`;
  const rows = (await db`SELECT machine_id, gaming_mode, last_seen FROM machine_heartbeats`) as never[];
  return NextResponse.json({ ok: true, telemetry: t, failover: computeFailover(rows) });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureTelemetrySchema();
  const rows = (await sql()`SELECT * FROM machine_heartbeats ORDER BY priority`) as Record<string, unknown>[];
  const machines = rows.map((r) => {
    const meta = isObj(r.meta) ? r.meta : {};
    const th = str(r.thermal_state ?? meta.thermal_state)?.toLowerCase() ?? null;
    return { ...r, temp_c: num(r.temp_c), thermal_state: th && (THERMAL_STATES as readonly string[]).includes(th) ? th : null };
  });
  return NextResponse.json({ machines, failover: computeFailover(rows as never[]) });
}
