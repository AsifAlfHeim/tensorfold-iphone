import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { bad, guardRead, num, readIngest } from "@/lib/http";
import { ensureNewsAccuracySchema } from "@/lib/migrate";
import { dueWindows, evaluateNewsOutcome, summarizeAccuracy } from "@/lib/newsAccuracy";

export const dynamic = "force-dynamic";
type O = Record<string, any>;

export async function loadAccuracySummary() {
  const rows = (await sql()`SELECT score, predicted_move_pct, outcome_15m, outcome_60m FROM news_catalysts
    WHERE published_at > now() - interval '90 days'`) as O[];
  return summarizeAccuracy(rows ?? []);
}

/** Summary + pending (watcher work queue) + recent evaluated. Session cookie or ingest credentials. */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureNewsAccuracySchema();
  const db = sql();
  const [summary, pendingRows, recent] = await Promise.all([
    loadAccuracySummary(),
    db`SELECT id, symbol, headline, published_at, score, predicted_move_pct, price_at_alert, evaluated_15m_at, evaluated_60m_at
      FROM news_catalysts WHERE symbol IS NOT NULL AND (evaluated_15m_at IS NULL OR evaluated_60m_at IS NULL)
      AND published_at > now() - interval '2 days' ORDER BY published_at DESC LIMIT 100` as Promise<O[]>,
    db`SELECT id, symbol, headline, published_at, score, predicted_move_pct, price_at_alert, price_15m, price_60m,
      move_15m_pct, move_60m_pct, outcome_15m, outcome_60m, evaluated_15m_at, evaluated_60m_at
      FROM news_catalysts WHERE evaluated_15m_at IS NOT NULL OR evaluated_60m_at IS NOT NULL
      ORDER BY published_at DESC LIMIT 50` as Promise<O[]>,
  ]);
  const now = Date.now();
  const pending = (pendingRows ?? []).map((r) => ({ ...r, due_windows: dueWindows(r, now) }));
  return NextResponse.json({ summary, pending, recent: recent ?? [] });
}

/** Watcher posts the observed price for a window; server computes move + outcome and persists. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const id = num(b.catalyst_id);
  if (id === null || !Number.isInteger(id)) return bad("catalyst_id required");
  const w = b.window;
  if (w !== "15m" && w !== "60m") return bad("window must be 15m or 60m");
  const actual = num(b.actual_price);
  if (actual === null || actual <= 0) return bad("actual_price must be > 0");
  await ensureNewsAccuracySchema();
  const db = sql();
  const row = ((await db`SELECT id, score, predicted_move_pct, price_at_alert FROM news_catalysts WHERE id = ${id}`) as O[])[0];
  if (!row) return NextResponse.json({ error: "not found" }, { status: 404 });
  const given = num(b.price_at_alert);
  const base = num(row.price_at_alert) ?? (given && given > 0 ? given : null);
  const { movePct, outcome } = evaluateNewsOutcome(num(row.predicted_move_pct), num(row.score), base, actual);
  if (w === "15m") await db`UPDATE news_catalysts SET price_at_alert = COALESCE(price_at_alert, ${base}), price_15m = ${actual},
      move_15m_pct = ${movePct}, outcome_15m = ${outcome}, evaluated_15m_at = CASE WHEN ${outcome} = 'pending' THEN NULL ELSE now() END WHERE id = ${id}`;
  else await db`UPDATE news_catalysts SET price_at_alert = COALESCE(price_at_alert, ${base}), price_60m = ${actual},
      move_60m_pct = ${movePct}, outcome_60m = ${outcome}, evaluated_60m_at = CASE WHEN ${outcome} = 'pending' THEN NULL ELSE now() END WHERE id = ${id}`;
  return NextResponse.json({ ok: true, catalyst_id: id, window: w, price_at_alert: base, actual_price: actual, move_pct: movePct, outcome });
}
