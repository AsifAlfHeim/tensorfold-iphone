import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { bad, guardRead, readIngest, str } from "@/lib/http";

export const dynamic = "force-dynamic";

/** Query: ?symbol=&limit=&id=&format=md|json. Any cloud agent with an API key can pull packets. */
export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const sym = q.get("symbol")?.toUpperCase() ?? null;
  const id = q.get("id") ? Number(q.get("id")) : null;
  const limit = Math.min(Math.max(Number(q.get("limit")) || 20, 1), 100);
  const rows = (await sql()`SELECT id, catalyst_id, symbol, title, packet_json, packet_md, created_at
    FROM event_packets WHERE (${sym}::text IS NULL OR symbol = ${sym}) AND (${id}::bigint IS NULL OR id = ${id})
    ORDER BY created_at DESC LIMIT ${limit}`) as { packet_md: string }[];
  if (q.get("format") === "md")
    return new Response(rows.map((r) => r.packet_md).join("\n\n---\n\n"), {
      headers: { "content-type": "text/markdown; charset=utf-8" },
    });
  return NextResponse.json({ packets: rows });
}

/** Manually add a custom packet: { title, symbol?, packet_json, packet_md } */
export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const { title, symbol, packet_json, packet_md } = r.body;
  if (!str(title) || !packet_json || !str(packet_md)) return bad("title, packet_json, packet_md required");
  await sql()`INSERT INTO event_packets (symbol, title, packet_json, packet_md)
    VALUES (${str(symbol)?.toUpperCase() ?? null}, ${str(title)}, ${JSON.stringify(packet_json)}::jsonb, ${str(packet_md)})`;
  return NextResponse.json({ ok: true });
}
