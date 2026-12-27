import { randomUUID } from "node:crypto";
import { sql } from "./db";

export type PriceAlert = { id: string; symbol: string; target_price: number; direction: "above" | "below"; label: string | null; note: string | null;
  active: boolean; triggered_at: string | null; triggered_price: number | null; created_at: string };
type O = Record<string, unknown>;
const n = (v: unknown) => (v === null || v === undefined || v === "" ? null : Number.isFinite(Number(v)) ? Number(v) : null);
const s = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : null);
const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };
export const SYMBOL_RE = /^[A-Z0-9^.\-=]{1,15}$/;

export function toAlert(r: O): PriceAlert {
  return { id: String(r.id), symbol: String(r.symbol).toUpperCase(), target_price: Number(r.target_price), direction: r.direction === "below" ? "below" : "above",
    label: s(r.label), note: s(r.note), active: r.active !== false, triggered_at: iso(r.triggered_at), triggered_price: n(r.triggered_price),
    created_at: iso(r.created_at) ?? new Date(0).toISOString() };
}

export function parseCreate(b: O): { symbol: string; target_price: number; direction: "above" | "below"; label: string | null; note: string | null } | string {
  const symbol = s(b.symbol)?.toUpperCase();
  if (!symbol || !SYMBOL_RE.test(symbol)) return "symbol required";
  const target = n(b.target_price);
  if (target === null || target <= 0) return "target_price must be a positive number";
  if (b.direction !== "above" && b.direction !== "below") return "direction must be above or below";
  if (b.label != null && typeof b.label !== "string") return "label must be a string";
  if (b.note != null && typeof b.note !== "string") return "note must be a string";
  return { symbol, target_price: target, direction: b.direction, label: s(b.label)?.slice(0, 200) ?? null, note: s(b.note)?.slice(0, 2000) ?? null };
}

/** True when price has crossed the target in the alert's direction. */
export const isCrossed = (a: Pick<PriceAlert, "direction" | "target_price">, price: number) =>
  a.direction === "above" ? price >= a.target_price : price <= a.target_price;

export async function listAlerts(symbol: string | null, active: boolean | null) {
  const rows = (await sql()`SELECT * FROM price_alerts WHERE (${symbol}::text IS NULL OR symbol = ${symbol})
    AND (${active}::boolean IS NULL OR active = ${active}) ORDER BY created_at DESC LIMIT 500`) as O[];
  return (rows ?? []).map(toAlert);
}

export async function createAlert(c: Exclude<ReturnType<typeof parseCreate>, string>) {
  const rows = (await sql()`INSERT INTO price_alerts (id, symbol, target_price, direction, label, note)
    VALUES (${randomUUID()}, ${c.symbol}, ${c.target_price}, ${c.direction}, ${c.label}, ${c.note}) RETURNING *`) as O[];
  return rows?.[0] ? toAlert(rows[0]) : null;
}

/** Marks triggered (deactivates) only if currently active, so repeated watcher posts don't double-notify. */
export async function triggerAlert(id: string, price: number | null): Promise<{ alert: PriceAlert | null; changed: boolean }> {
  const rows = (await sql()`UPDATE price_alerts SET active = FALSE, triggered_at = now(), triggered_price = ${price}
    WHERE id = ${id} AND active = TRUE RETURNING *`) as O[];
  if (rows?.[0]) return { alert: toAlert(rows[0]), changed: true };
  const cur = (await sql()`SELECT * FROM price_alerts WHERE id = ${id}`) as O[];
  return { alert: cur?.[0] ? toAlert(cur[0]) : null, changed: false };
}

export async function setActive(id: string, active: boolean) {
  const rows = (await sql()`UPDATE price_alerts SET active = ${active},
    triggered_at = CASE WHEN ${active}::boolean THEN NULL ELSE triggered_at END,
    triggered_price = CASE WHEN ${active}::boolean THEN NULL ELSE triggered_price END
    WHERE id = ${id} RETURNING *`) as O[];
  return rows?.[0] ? toAlert(rows[0]) : null;
}

export async function deleteAlert(id: string) {
  const rows = (await sql()`DELETE FROM price_alerts WHERE id = ${id} RETURNING id`) as O[];
  return !!rows?.[0];
}
