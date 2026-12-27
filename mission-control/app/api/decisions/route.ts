import { NextResponse } from "next/server";
import { authorize } from "@/lib/auth";
import { bad, guardRead, isObj, unauthorized } from "@/lib/http";
import { ensureDecisionsSchema } from "@/lib/migrate";
import { ACTIONS, loadDecisions, parseDecisions, parseLimit, upsertDecisions } from "@/lib/decisions";

export const dynamic = "force-dynamic";

/** GET /api/decisions?symbol=&action=&limit=50 */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const action = q.get("action")?.toLowerCase() || null;
  if (action && action !== "all" && !(ACTIONS as readonly string[]).includes(action)) return bad("action must be enter|trim|exit|skip");
  await ensureDecisionsSchema();
  return NextResponse.json(await loadDecisions({ symbol: q.get("symbol") || null, action: action === "all" ? null : action, limit: parseLimit(q.get("limit")) }));
}

/** POST a single decision, { decisions: [...] }, or [...] */
export async function POST(req: Request) {
  const raw = await req.text();
  if (!authorize(req, raw, { ingest: true })) return unauthorized();
  let body: unknown;
  try { body = JSON.parse(raw || "null"); } catch { return bad("invalid JSON"); }
  const list = Array.isArray(body) ? body : isObj(body) && Array.isArray(body.decisions) ? body.decisions : isObj(body) ? [body] : null;
  if (!list) return bad("body must be a decision, { decisions: [...] } or an array");
  if (!list.length) return bad("decisions must not be empty");
  const ds = parseDecisions(list);
  if (typeof ds === "string") return bad(ds);
  await ensureDecisionsSchema();
  await upsertDecisions(ds);
  return NextResponse.json({ ok: true, decisions_upserted: ds.length, ids: ds.map((d) => d.id) });
}
