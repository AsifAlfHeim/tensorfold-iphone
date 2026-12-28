import { randomUUID } from "node:crypto";
import { sql } from "./db";
import { isObj, num, str, ts } from "./http";
import { humanizeLabel, normalizeConfidence } from "./marketFields";

export const ACTIONS = ["enter", "trim", "exit", "skip"] as const;
export type Action = (typeof ACTIONS)[number];
export type Decision = {
  id: string; timestamp: string | null; symbol: string; action: Action; day_type: string | null; strategy: string | null;
  catalyst_summary: string | null; technical_triggers: string[]; risk_math: Record<string, unknown>; rationale: string;
  post_trade_lesson: string | null; position_id: string | null; trade_id: string | null;
};

const ALIAS: Record<string, Action> = { entered: "enter", entry: "enter", buy: "enter", trimmed: "trim", scale_out: "trim",
  exited: "exit", close: "exit", closed: "exit", skipped: "skip", pass: "skip" };

/** string | string[] | comma/newline-separated string -> string[] */
export function normalizeTriggers(v: unknown): string[] {
  if (Array.isArray(v)) return v.map((x) => (typeof x === "string" ? x.trim() : x === null || x === undefined ? "" : String(x))).filter(Boolean);
  if (typeof v === "string") return v.split(/[,\n;|]/).map((s) => s.trim()).filter(Boolean);
  return [];
}

const jsonObj = (v: unknown): Record<string, unknown> | null => {
  if (isObj(v)) return v;
  if (typeof v === "string") { try { const p = JSON.parse(v); return isObj(p) ? p : null; } catch { return null; } }
  return null;
};

/** Accepts `thought_process` or alias `reasoning` (object or JSON string; plain strings become { rationale }). */
export function parseThoughtProcess(b: Record<string, unknown>): Record<string, unknown> | null {
  const v = b.thought_process ?? b.reasoning;
  if (v === undefined || v === null || v === "") return null;
  const o = jsonObj(v) ?? (typeof v === "string" ? { rationale: v } : null);
  if (!o) return null;
  return o.technical_triggers !== undefined ? { ...o, technical_triggers: normalizeTriggers(o.technical_triggers) } : o;
}

export function parseDecision(d: unknown, i: number): Decision | string {
  if (!isObj(d)) return `decisions[${i}] must be an object`;
  const symbol = str(d.symbol)?.toUpperCase();
  if (!symbol) return `decisions[${i}].symbol required`;
  const raw = str(d.action)?.toLowerCase() ?? "";
  const action = (ACTIONS as readonly string[]).includes(raw) ? (raw as Action) : ALIAS[raw];
  if (!action) return `decisions[${i}].action must be enter|trim|exit|skip`;
  const rationale = str(d.rationale) ?? str(d.reason);
  if (!rationale) return `decisions[${i}].rationale required`;
  const risk = d.risk_math === undefined || d.risk_math === null ? {} : jsonObj(d.risk_math);
  if (!risk) return `decisions[${i}].risk_math must be an object`;
  return {
    id: str(d.id) ?? randomUUID(), timestamp: ts(d.timestamp ?? d.ts ?? d.at), symbol, action,
    day_type: str(d.day_type), strategy: str(d.strategy), catalyst_summary: str(d.catalyst_summary),
    technical_triggers: normalizeTriggers(d.technical_triggers), risk_math: risk, rationale,
    post_trade_lesson: str(d.post_trade_lesson), position_id: d.position_id == null ? null : String(d.position_id),
    trade_id: d.trade_id == null ? null : String(d.trade_id),
  };
}

export function parseDecisions(list: unknown[]): Decision[] | string {
  const out = list.map(parseDecision);
  const err = out.find((x) => typeof x === "string");
  return err ? (err as string) : (out as Decision[]);
}

export async function upsertDecisions(ds: Decision[]) {
  const db = sql();
  for (const d of ds) {
    await db`
      INSERT INTO trade_decisions (id, timestamp, symbol, action, day_type, strategy, catalyst_summary, technical_triggers,
        risk_math, rationale, post_trade_lesson, position_id, trade_id)
      VALUES (${d.id}, COALESCE(${d.timestamp}::timestamptz, now()), ${d.symbol}, ${d.action}, ${d.day_type}, ${d.strategy},
        ${d.catalyst_summary}, ${JSON.stringify(d.technical_triggers)}::jsonb, ${JSON.stringify(d.risk_math)}::jsonb,
        ${d.rationale}, ${d.post_trade_lesson}, ${d.position_id}, ${d.trade_id})
      ON CONFLICT (id) DO UPDATE SET timestamp = EXCLUDED.timestamp, symbol = EXCLUDED.symbol, action = EXCLUDED.action,
        day_type = EXCLUDED.day_type, strategy = EXCLUDED.strategy, catalyst_summary = EXCLUDED.catalyst_summary,
        technical_triggers = EXCLUDED.technical_triggers, risk_math = EXCLUDED.risk_math, rationale = EXCLUDED.rationale,
        post_trade_lesson = EXCLUDED.post_trade_lesson, position_id = EXCLUDED.position_id, trade_id = EXCLUDED.trade_id`;
  }
  return ds.length;
}

export function toDecision(r: Record<string, any>) {
  const risk = jsonObj(r.risk_math) ?? {};
  let trig: unknown = r.technical_triggers;
  if (typeof trig === "string") { try { trig = JSON.parse(trig); } catch { /* keep string */ } }
  return {
    ...r, timestamp: r.timestamp ? new Date(r.timestamp).toISOString() : null,
    created_at: r.created_at ? new Date(r.created_at).toISOString() : null,
    technical_triggers: normalizeTriggers(trig),
    day_type: humanizeLabel(r.day_type) || null,
    risk_math: risk.confidence === undefined || risk.confidence === null ? risk : { ...risk, confidence: normalizeConfidence(risk.confidence) },
  };
}

export async function loadDecisions(opts: { symbol?: string | null; action?: string | null; limit?: number } = {}) {
  const db = sql();
  const symbol = opts.symbol ? opts.symbol.toUpperCase() : null;
  const action = opts.action ?? null;
  const limit = Math.max(1, Math.min(500, opts.limit ?? 50));
  const [rows, counts] = (await Promise.all([
    db`SELECT * FROM trade_decisions WHERE (${symbol}::text IS NULL OR symbol = ${symbol}) AND (${action}::text IS NULL OR action = ${action})
       ORDER BY timestamp DESC, created_at DESC LIMIT ${limit}`,
    db`SELECT action, COUNT(*)::int AS n FROM trade_decisions WHERE (${symbol}::text IS NULL OR symbol = ${symbol}) GROUP BY action`,
  ])) as Record<string, any>[][];
  const c = { all: 0, enter: 0, trim: 0, exit: 0, skip: 0 };
  for (const r of counts ?? []) if (r && r.action in c) { const v = Number(r.n ?? 0) || 0; (c as any)[r.action] = v; c.all += v; }
  return { decisions: (rows ?? []).filter((r) => r && r.id !== undefined).map(toDecision), counts: c };
}

export const parseLimit = (v: string | null) => { const n = num(v); return n === null ? 50 : Math.floor(n); };
