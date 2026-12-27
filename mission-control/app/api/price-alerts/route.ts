import { NextResponse } from "next/server";
import { sendApnsAlert } from "@/lib/apns";
import { bad, guardRead, num, readAuthed, str } from "@/lib/http";
import { ensurePriceAlertsSchema } from "@/lib/migrate";
import { createAlert, deleteAlert, listAlerts, parseCreate, setActive, triggerAlert, type PriceAlert } from "@/lib/priceAlerts";

export const dynamic = "force-dynamic";
const notFound = () => NextResponse.json({ error: "alert not found" }, { status: 404 });

async function push(a: PriceAlert): Promise<boolean> {
  try {
    const r = await sendApnsAlert({
      title: `Alena Price Alert: ${a.symbol}`,
      body: `${a.symbol} ${a.direction === "above" ? "crossed above" : "fell below"} ${a.target_price}${a.triggered_price !== null ? ` (last ${a.triggered_price})` : ""}${a.label ? ` - ${a.label}` : ""}`,
      sound: "default", data: { event_type: "price_alert", alert_id: a.id, symbol: a.symbol, price: a.triggered_price },
    });
    return r.sent > 0;
  } catch { return false; }
}

async function trigger(b: Record<string, unknown>) {
  const id = str(b.id);
  if (!id) return bad("id required");
  const price = b.triggered_price == null ? null : num(b.triggered_price);
  if (b.triggered_price != null && price === null) return bad("triggered_price must be a number");
  const { alert, changed } = await triggerAlert(id, price);
  if (!alert) return notFound();
  return NextResponse.json({ ok: true, alert, apns_sent: changed ? await push(alert) : false });
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  const q = new URL(req.url).searchParams;
  const symbol = str(q.get("symbol"))?.toUpperCase() ?? null;
  const a = q.get("active");
  const active = a === "true" || a === "1" ? true : a === "false" || a === "0" ? false : null;
  await ensurePriceAlertsSchema();
  return NextResponse.json({ alerts: await listAlerts(symbol, active) });
}

export async function POST(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  await ensurePriceAlertsSchema();
  if (r.body.mark_triggered === true) return trigger(r.body);
  const c = parseCreate(r.body);
  if (typeof c === "string") return bad(c);
  const alert = await createAlert(c);
  return NextResponse.json({ ok: true, alert });
}

export async function PATCH(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const b = r.body;
  const id = str(b.id);
  if (!id) return bad("id required");
  await ensurePriceAlertsSchema();
  if (b.mark_triggered === true) return trigger(b);
  if (typeof b.active !== "boolean") return bad("active (boolean) or mark_triggered required");
  const alert = await setActive(id, b.active);
  return alert ? NextResponse.json({ ok: true, alert }) : notFound();
}

export async function DELETE(req: Request) {
  const r = await readAuthed(req);
  if (r instanceof Response) return r;
  const id = str(new URL(req.url).searchParams.get("id")) ?? str(r.body.id);
  if (!id) return bad("id required");
  await ensurePriceAlertsSchema();
  return (await deleteAlert(id)) ? NextResponse.json({ ok: true, deleted: id }) : notFound();
}
