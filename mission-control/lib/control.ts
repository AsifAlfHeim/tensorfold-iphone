import { sql } from "./db";
import { ensureControlSchema } from "./migrate";
import { isDate, str, todayEt } from "./http";
import { signBody } from "./auth";

type Row = Record<string, unknown>;
export const RISK_PREFS = ["conservative", "standard", "aggressive"] as const;
export type RiskPref = (typeof RISK_PREFS)[number];
export const isRiskPref = (v: unknown): v is RiskPref => typeof v === "string" && (RISK_PREFS as readonly string[]).includes(v);

export type Control = {
  trading_date: string; paused_new_entries: boolean; risk_preference: RiskPref; note: string | null;
  reroll_requested_at: string | null; reroll_acknowledged_at: string | null; reroll_pending: boolean;
  updated_by: string | null; updated_at: string | null;
};

const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };

/** Pending when a reroll was requested and not acknowledged at/after the request. */
export function rerollPending(requested: string | null, acknowledged: string | null): boolean {
  if (!requested) return false;
  return !acknowledged || Date.parse(acknowledged) < Date.parse(requested);
}

export function toControl(r: Row | null | undefined, date: string): Control {
  const req = iso(r?.reroll_requested_at), ack = iso(r?.reroll_acknowledged_at);
  return {
    trading_date: r?.trading_date ? String(r.trading_date).slice(0, 10) : date,
    paused_new_entries: r?.paused_new_entries === true,
    risk_preference: isRiskPref(r?.risk_preference) ? r.risk_preference : "standard",
    note: str(r?.note), reroll_requested_at: req, reroll_acknowledged_at: ack, reroll_pending: rerollPending(req, ack),
    updated_by: str(r?.updated_by), updated_at: iso(r?.updated_at),
  };
}

export async function loadControl(date: string = todayEt()): Promise<Control> {
  await ensureControlSchema();
  const rows = (await sql()`SELECT trading_date::text AS trading_date, paused_new_entries, risk_preference, note,
    reroll_requested_at, reroll_acknowledged_at, updated_by, updated_at FROM daily_control WHERE trading_date = ${date}::date`) as Row[];
  return toControl(rows?.[0], date);
}

export type ControlPatch = {
  date: string; paused_new_entries: boolean | null; risk_preference: RiskPref | null;
  has_note: boolean; note: string | null; reroll_plan: boolean; ack_reroll: boolean; updated_by: string | null;
};

export function parseControlBody(b: Row, now = new Date()): ControlPatch | string {
  const date = b.date === undefined || b.date === null || b.date === "" ? todayEt(now) : b.date;
  if (!isDate(date)) return "date must be YYYY-MM-DD";
  if (b.paused_new_entries !== undefined && typeof b.paused_new_entries !== "boolean") return "paused_new_entries must be a boolean";
  if (b.risk_preference !== undefined && !isRiskPref(b.risk_preference)) return "risk_preference must be conservative, standard, or aggressive";
  if (b.note !== undefined && b.note !== null && typeof b.note !== "string") return "note must be a string";
  if (typeof b.note === "string" && b.note.length > 2000) return "note must be at most 2000 characters";
  return {
    date, paused_new_entries: typeof b.paused_new_entries === "boolean" ? b.paused_new_entries : null,
    risk_preference: isRiskPref(b.risk_preference) ? b.risk_preference : null,
    has_note: b.note !== undefined, note: typeof b.note === "string" ? b.note.trim() || null : null,
    reroll_plan: b.reroll_plan === true, ack_reroll: b.ack_reroll === true && b.reroll_plan !== true, updated_by: str(b.updated_by),
  };
}

export async function applyControl(p: ControlPatch): Promise<Control> {
  await ensureControlSchema();
  const rows = (await sql()`
    INSERT INTO daily_control (trading_date, paused_new_entries, risk_preference, note, reroll_requested_at, reroll_acknowledged_at, updated_by, updated_at)
    VALUES (${p.date}::date, COALESCE(${p.paused_new_entries}::boolean, FALSE), COALESCE(${p.risk_preference}::text, 'standard'), ${p.note},
      CASE WHEN ${p.reroll_plan}::boolean THEN now() END, CASE WHEN ${p.ack_reroll}::boolean THEN now() END, ${p.updated_by}, now())
    ON CONFLICT (trading_date) DO UPDATE SET
      paused_new_entries = COALESCE(${p.paused_new_entries}::boolean, daily_control.paused_new_entries),
      risk_preference = COALESCE(${p.risk_preference}::text, daily_control.risk_preference),
      note = CASE WHEN ${p.has_note}::boolean THEN EXCLUDED.note ELSE daily_control.note END,
      reroll_requested_at = CASE WHEN ${p.reroll_plan}::boolean THEN now() ELSE daily_control.reroll_requested_at END,
      reroll_acknowledged_at = CASE WHEN ${p.reroll_plan}::boolean THEN NULL WHEN ${p.ack_reroll}::boolean THEN now() ELSE daily_control.reroll_acknowledged_at END,
      updated_by = COALESCE(EXCLUDED.updated_by, daily_control.updated_by), updated_at = now()
    RETURNING trading_date::text AS trading_date, paused_new_entries, risk_preference, note, reroll_requested_at, reroll_acknowledged_at, updated_by, updated_at`) as Row[];
  return toControl(rows?.[0], p.date);
}

/** Fail-open POST to BROKERAGE_REROLL_WEBHOOK_URL (3s timeout). Returns true only on a 2xx. */
export async function dispatchReroll(control: Control): Promise<boolean> {
  const url = process.env.BROKERAGE_REROLL_WEBHOOK_URL;
  if (!url) return false;
  try {
    const body = JSON.stringify({ event_type: "reroll_plan", ...control });
    const headers: Record<string, string> = { "content-type": "application/json" };
    const secret = process.env.BROKERAGE_REROLL_WEBHOOK_SECRET || process.env.GROK_WEBHOOK_SECRET;
    if (secret) { const sig = signBody(secret, body); headers["x-signature"] = sig; headers["stripe-signature"] = sig; }
    const res = await fetch(url, { method: "POST", headers, signal: AbortSignal.timeout(3000), body });
    return res.ok;
  } catch {
    return false;
  }
}
