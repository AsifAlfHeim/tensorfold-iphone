import { NextResponse } from "next/server";
import { bad, guardRead, readIngest } from "@/lib/http";
import { ensureMarketInternalsSchema } from "@/lib/migrate";
import { loadInternals, parseIngestItems, upsertInternals, watcherResponse } from "@/lib/marketInternals";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  return NextResponse.json(await loadInternals());
}

/** Watcher ingest: { items: [{ symbol, price, change, change_pct, updated_at? }] }. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const items = parseIngestItems(r.body.items);
  if (typeof items === "string") return bad(items);
  await ensureMarketInternalsSchema();
  await upsertInternals(items);
  return NextResponse.json({ ok: true, upserted: items.length, ...watcherResponse(items) });
}
