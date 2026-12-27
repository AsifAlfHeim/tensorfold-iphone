import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { orderFocus, parseFocusBody, STALE_HOURS, toFocusItem } from "@/lib/focus";
import { bad, guardRead, readIngest } from "@/lib/http";
import { ensureFocusSchema } from "@/lib/migrate";

export const dynamic = "force-dynamic";

/** Body: { items?: FocusItemInput[], item?: FocusItemInput, replace_source?, clear_stale? } */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const parsed = parseFocusBody(r.body);
  if (typeof parsed === "string") return bad(parsed);
  await ensureFocusSchema();
  const db = sql();
  const sources = [...new Set([parsed.replace_source, ...parsed.items.map((i) => i.source)].filter(Boolean))] as string[];
  if (parsed.replace_source) await db`DELETE FROM focus_items WHERE source = ${parsed.replace_source}`;
  if (parsed.clear_stale)
    for (const s of sources)
      await db`DELETE FROM focus_items WHERE source = ${s} AND updated_at < now() - make_interval(hours => ${STALE_HOURS})`;
  for (const i of parsed.items) {
    await db`
      INSERT INTO focus_items (symbol, source, price, change_pct, catalyst, predicted_direction, confidence, day_type_fit,
        levels, playbook_strategy, notes, updated_at)
      VALUES (${i.symbol}, ${i.source}, ${i.price}, ${i.change_pct}, ${i.catalyst}, ${i.predicted_direction}, ${i.confidence},
        ${i.day_type_fit}, ${JSON.stringify(i.levels)}::jsonb, ${i.playbook_strategy}, ${i.notes}, ${i.updated_at})
      ON CONFLICT (symbol, source) DO UPDATE SET price = EXCLUDED.price, change_pct = EXCLUDED.change_pct,
        catalyst = EXCLUDED.catalyst, predicted_direction = EXCLUDED.predicted_direction, confidence = EXCLUDED.confidence,
        day_type_fit = EXCLUDED.day_type_fit, levels = EXCLUDED.levels, playbook_strategy = EXCLUDED.playbook_strategy,
        notes = EXCLUDED.notes, updated_at = EXCLUDED.updated_at`;
  }
  return NextResponse.json({ ok: true, upserted: parsed.items.length, symbols: parsed.items.map((i) => i.symbol) });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureFocusSchema();
  const rows = (await sql()`SELECT * FROM focus_items ORDER BY updated_at DESC LIMIT 100`) as Record<string, unknown>[];
  const items = orderFocus(rows.map(toFocusItem));
  const latest = items.reduce<string | null>((m, i) => (!m || i.updated_at > m ? i.updated_at : m), null);
  return NextResponse.json({ items, updated_at: latest });
}
