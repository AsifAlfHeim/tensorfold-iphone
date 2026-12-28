import { NextResponse } from "next/server";
import { authorize } from "@/lib/auth";
import { bad, guardRead, isObj, str, unauthorized } from "@/lib/http";
import { ensureCashflowsSchema, ensureWeeklyScorecardSchema } from "@/lib/migrate";
import { defaultWeek, isWeekParam, loadWeeklyScorecard, saveWeeklyScorecard, weekStartOf } from "@/lib/weeklyScorecard";

export const dynamic = "force-dynamic";

/** GET /api/scorecard/weekly?week=YYYY-MM-DD (any date; snaps to that week's Monday). */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const w = new URL(req.url).searchParams.get("week");
  if (w !== null && w !== "" && !isWeekParam(w)) return bad("week must be YYYY-MM-DD");
  await Promise.all([ensureCashflowsSchema(), ensureWeeklyScorecardSchema()]);
  return NextResponse.json(await loadWeeklyScorecard(w ? weekStartOf(w) : defaultWeek()));
}

/** Regenerate + persist a week's scorecard (optional { week, summary_note }). */
export async function POST(req: Request) {
  const raw = await req.text();
  if (!authorize(req, raw)) return unauthorized();
  let body: Record<string, unknown> = {};
  if (raw.trim()) {
    try { const j = JSON.parse(raw); if (!isObj(j)) return bad("body must be a JSON object"); body = j; } catch { return bad("invalid JSON"); }
  }
  const w = str(body.week) ?? str(body.week_start);
  if (w && !isWeekParam(w)) return bad("week must be YYYY-MM-DD");
  await Promise.all([ensureCashflowsSchema(), ensureWeeklyScorecardSchema()]);
  const note = typeof body.summary_note === "string" ? body.summary_note.trim().slice(0, 1000) : null;
  const card = await loadWeeklyScorecard(w ? weekStartOf(w) : defaultWeek());
  const out = note ? { ...card, summary_note: note } : card;
  await saveWeeklyScorecard(out, note);
  return NextResponse.json({ ok: true, ...out });
}
