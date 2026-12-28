import { NextResponse } from "next/server";
import { sendApnsAlert } from "@/lib/apns";
import { sql } from "@/lib/db";
import { forwardToGrok } from "@/lib/forward";
import { bad, guardRead, num, readIngest, str, ts } from "@/lib/http";
import { confidenceFraction } from "@/lib/marketFields";
import { ensureNewsAccuracySchema } from "@/lib/migrate";
import { summarizeAccuracy } from "@/lib/newsAccuracy";
import { buildPacket, packetToMarkdown } from "@/lib/packets";

export const dynamic = "force-dynamic";
const ALERT_SCORE = 0.7;

/** Ingest a scored headline. Auto-builds an Event Packet; strong catalysts are forwarded to Grok Bot + APNs. */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const headline = str(b.headline);
  if (!headline) return bad("headline required");
  const symbol = str(b.symbol)?.toUpperCase() ?? null;
  const c = {
    symbol, headline, source: str(b.source), url: str(b.url), score: num(b.score),
    predicted_move_pct: num(b.predicted_move_pct), confidence: confidenceFraction(b.confidence),
    scored_by: str(b.scored_by), rationale: str(b.rationale),
  };
  const accuracy = await ensureNewsAccuracySchema();
  const db = sql();
  // price_at_alert captured from market_snapshots at insert (only once the accuracy columns are known to exist).
  const rows = (accuracy
    ? await db`
    INSERT INTO news_catalysts (symbol, headline, source, url, published_at, score, predicted_move_pct, confidence, scored_by, rationale, price_at_alert)
    VALUES (${symbol}, ${headline}, ${c.source}, ${c.url}, COALESCE(${ts(b.published_at)}::timestamptz, now()),
      ${c.score}, ${c.predicted_move_pct}, ${c.confidence}, ${c.scored_by}, ${c.rationale},
      (SELECT price::double precision FROM market_snapshots WHERE symbol = ${symbol}))
    ON CONFLICT (headline, source) DO NOTHING RETURNING id`
    : await db`
    INSERT INTO news_catalysts (symbol, headline, source, url, published_at, score, predicted_move_pct, confidence, scored_by, rationale)
    VALUES (${symbol}, ${headline}, ${c.source}, ${c.url}, COALESCE(${ts(b.published_at)}::timestamptz, now()),
      ${c.score}, ${c.predicted_move_pct}, ${c.confidence}, ${c.scored_by}, ${c.rationale})
    ON CONFLICT (headline, source) DO NOTHING RETURNING id`) as { id: number }[];
  if (!rows.length) return NextResponse.json({ ok: true, duplicate: true });
  const id = rows[0].id;
  const mk = symbol ? ((await db`SELECT * FROM market_snapshots WHERE symbol = ${symbol}`) as Record<string, unknown>[])[0] : null;
  const packet = buildPacket({ ...c, id }, mk);
  await db`INSERT INTO event_packets (catalyst_id, symbol, title, packet_json, packet_md)
    VALUES (${id}, ${symbol}, ${headline}, ${JSON.stringify(packet)}::jsonb, ${packetToMarkdown(packet)})`;

  const isStrong = Math.abs(c.score ?? 0) >= ALERT_SCORE;
  const [forwarded, apns] = isStrong
    ? await Promise.all([
        forwardToGrok("catalyst", packet),
        sendApnsAlert({
          title: symbol ? `Alena Catalyst: ${symbol}` : "Alena Catalyst",
          body: headline,
          sound: "default",
          data: { event_type: "catalyst", id, symbol },
        }).catch(() => null),
      ])
    : [null, null];

  return NextResponse.json({ ok: true, id, forwarded, apns });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const sym = new URL(req.url).searchParams.get("symbol")?.toUpperCase() ?? null;
  await ensureNewsAccuracySchema();
  const db = sql();
  const rows = await db`SELECT * FROM news_catalysts WHERE (${sym}::text IS NULL OR symbol = ${sym})
    ORDER BY published_at DESC LIMIT 50`;
  let accRows: Record<string, unknown>[] = [];
  try {
    accRows = ((await db`SELECT score, predicted_move_pct, outcome_15m, outcome_60m FROM news_catalysts
      WHERE published_at > now() - interval '90 days'`) as Record<string, unknown>[]) ?? [];
  } catch { accRows = []; }
  return NextResponse.json({ catalysts: ((rows ?? []) as Record<string, unknown>[]).map((c) => (c.confidence === undefined || c.confidence === null ? c : { ...c, confidence: confidenceFraction(c.confidence) })), accuracy_summary: summarizeAccuracy(accRows) });
}
