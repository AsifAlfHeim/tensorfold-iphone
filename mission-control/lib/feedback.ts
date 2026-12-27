import { randomUUID } from "node:crypto";
/** Round 5: quick feedback notes on trades / decisions / briefs. */
export const TARGET_TYPES = ["trade", "decision", "brief"] as const;
export type TargetType = (typeof TARGET_TYPES)[number];
export type TradeFeedback = { id: string; target_type: TargetType; target_id: string; symbol: string | null; reaction: string | null; note: string; unread: boolean; read_at: string | null; created_at: string };
type O = Record<string, unknown>;
const s = (v: unknown, max = 2000) => (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null);

export function parseFeedbackCreate(b: O): { ok: true; value: Omit<TradeFeedback, "unread" | "read_at" | "created_at"> } | { ok: false; error: string } {
  const target_type = s(b?.target_type)?.toLowerCase();
  if (!target_type || !(TARGET_TYPES as readonly string[]).includes(target_type)) return { ok: false, error: "target_type must be trade, decision, or brief" };
  const target_id = typeof b.target_id === "number" && Number.isFinite(b.target_id) ? String(b.target_id) : s(b.target_id, 200);
  if (!target_id) return { ok: false, error: "target_id required" };
  const note = s(b.note);
  if (!note) return { ok: false, error: "note required" };
  return { ok: true, value: { id: s(b.id, 100) ?? `fb_${randomUUID()}`, target_type: target_type as TargetType, target_id, symbol: s(b.symbol, 16)?.toUpperCase() ?? null, reaction: s(b.reaction, 40), note } };
}

export const toFeedback = (r: O): TradeFeedback => ({
  id: String(r.id), target_type: r.target_type as TargetType, target_id: String(r.target_id), symbol: (r.symbol as string) ?? null,
  reaction: (r.reaction as string) ?? null, note: String(r.note ?? ""), unread: r.unread !== false,
  read_at: r.read_at ? new Date(String(r.read_at)).toISOString() : null, created_at: r.created_at ? new Date(String(r.created_at)).toISOString() : new Date().toISOString(),
});
