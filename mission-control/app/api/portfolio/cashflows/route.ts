import { NextResponse } from "next/server";
import { authorize } from "@/lib/auth";
import { sql } from "@/lib/db";
import { bad, guardRead, isObj, unauthorized } from "@/lib/http";
import { ensureCashflowsSchema } from "@/lib/migrate";
import { loadCashflows, parseCashflowInput, summarizeCashflows, toCashflow } from "@/lib/cashflows";

export const dynamic = "force-dynamic";
type Row = Record<string, unknown>;

async function readBody(req: Request): Promise<{ body: Row } | Response> {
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
const summary = async () => summarizeCashflows(await loadCashflows(5000));

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureCashflowsSchema();
  const cashflows = await loadCashflows();
  return NextResponse.json({ cashflows, summary: summarizeCashflows(cashflows) });
}

/** Log a deposit/withdrawal. Session cookie, Bearer INGEST_API_KEY, or HMAC. */
export async function POST(req: Request) {
  const r = await readBody(req);
  if (r instanceof Response) return r;
  const v = parseCashflowInput(r.body);
  if (typeof v === "string") return bad(v);
  await ensureCashflowsSchema();
  const rows = (await sql()`
    INSERT INTO portfolio_cashflows (occurred_at, amount, flow_type, note)
    VALUES (COALESCE(${v.occurred_at}::timestamptz, now()), ${v.amount}, ${v.flow_type}, ${v.note})
    RETURNING id, occurred_at, amount, flow_type, note, created_at`) as Row[];
  const now = new Date().toISOString();
  const cashflow = toCashflow(rows?.[0] && rows[0].amount !== undefined ? rows[0] : { id: null, occurred_at: v.occurred_at ?? now, amount: v.amount, flow_type: v.flow_type, note: v.note, created_at: now });
  return NextResponse.json({ ok: true, cashflow, summary: await summary() }, { status: 201 });
}

/** Delete by ?id=<id> or { id }. */
export async function DELETE(req: Request) {
  const r = await readBody(req);
  if (r instanceof Response) return r;
  const raw = new URL(req.url).searchParams.get("id") ?? r.body.id;
  const id = Number(raw);
  if (raw === null || raw === undefined || raw === "" || !Number.isInteger(id) || id <= 0) return bad("id required");
  await ensureCashflowsSchema();
  await sql()`DELETE FROM portfolio_cashflows WHERE id = ${id}`;
  return NextResponse.json({ ok: true, deleted_id: id, summary: await summary() });
}
