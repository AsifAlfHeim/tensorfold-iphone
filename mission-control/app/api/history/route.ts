import { NextResponse } from "next/server";
import { bad, guardRead, isObj, num, readAuthed, str } from "@/lib/http";
import { ensureTickerHistorySchema } from "@/lib/migrate";
import { ASSET_CLASSES, ASSET_FILTERS, EVENT_FILTERS, EVENT_TYPES, listTickerHistory, normalizeHistorySymbol, recordTickerHistory,
  type AssetClass, type HistoryEventType, type OptionLegSummary } from "@/lib/tickerHistory";

export const dynamic = "force-dynamic";

/** GET /api/history?event_type=all|viewed|traded&asset_class=all|stock|etf|option|multi_leg|crypto|options|equities&limit=100 */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const eventType = q.get("event_type") || "all", assetClass = q.get("asset_class") || "all";
  if (!(EVENT_FILTERS as readonly string[]).includes(eventType)) return bad(`event_type must be ${EVENT_FILTERS.join("|")}`);
  if (!(ASSET_FILTERS as readonly string[]).includes(assetClass)) return bad(`asset_class must be ${ASSET_FILTERS.join("|")}`);
  const limit = q.get("limit") ? num(q.get("limit")) : 100;
  if (limit === null || limit < 1) return bad("limit must be a positive number");
  await ensureTickerHistorySchema();
  return NextResponse.json({ ...(await listTickerHistory({ eventType, assetClass, limit })), event_type: eventType, asset_class: assetClass });
}

/** POST { symbol, asset_class?, event_type?, display_label?, legs?, price?, source? } */
export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const symbol = normalizeHistorySymbol(b.symbol);
  if (!symbol) return bad("symbol required");
  const ac = str(b.asset_class), ev = str(b.event_type);
  if (ac && !ASSET_CLASSES.includes(ac as AssetClass)) return bad(`asset_class must be ${ASSET_CLASSES.join("|")}`);
  if (ev && !EVENT_TYPES.includes(ev as HistoryEventType)) return bad("event_type must be viewed|traded");
  if (b.legs !== undefined && b.legs !== null && !Array.isArray(b.legs)) return bad("legs must be an array");
  if (b.legs && (b.legs as unknown[]).some((l) => !isObj(l))) return bad("legs must be objects");
  const price = b.price === undefined || b.price === null ? null : num(b.price);
  if (b.price !== undefined && b.price !== null && price === null) return bad("price must be a number");
  await ensureTickerHistorySchema();
  const entry = await recordTickerHistory({ symbol, asset_class: ac as AssetClass | null, event_type: ev as HistoryEventType | null,
    display_label: str(b.display_label), legs: (b.legs as OptionLegSummary[] | null) ?? null, price, source: str(b.source) });
  return NextResponse.json({ ok: true, entry }, { status: 201 });
}
