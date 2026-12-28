import { sql } from "./db";
import { ensureBriefsSchema } from "./migrate";
import { isDate, isObj, str, todayEt } from "./http";
import { humanizeLabel, normalizeConfidence } from "./marketFields";
import { normalizeTicker } from "./watchlist";

type Row = Record<string, unknown>;
export const BRIEF_TYPES = ["pre_market", "post_close"] as const;
export type BriefType = (typeof BRIEF_TYPES)[number];
export const isBriefType = (v: unknown): v is BriefType => typeof v === "string" && (BRIEF_TYPES as readonly string[]).includes(v);

export type Brief = {
  id: number | null; date: string; type: BriefType; title: string; regime: string | null; summary: string;
  bullets: unknown[]; focus_symbols: string[]; metrics: Record<string, unknown>; lessons: unknown[];
  source: string; created_at: string | null; updated_at: string | null;
};

const parseJson = (v: unknown): unknown => { if (typeof v !== "string") return v; try { return JSON.parse(v); } catch { return v; } };
const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };

/** String (newline-separated) or array -> trimmed list. Objects in arrays are kept as-is. */
export function normalizeList(v: unknown): unknown[] {
  const p = parseJson(v);
  const xs = Array.isArray(p) ? p : typeof p === "string" ? p.split(/\r?\n/) : [];
  return xs.map((x) => (typeof x === "string" ? x.replace(/^\s*[-*•]\s*/, "").trim() : x))
    .filter((x) => (typeof x === "string" ? x.length > 0 : isObj(x)));
}

/** String ("NVDA, TSLA") or array -> uppercase, validated, de-duplicated tickers. */
export function normalizeSymbols(v: unknown): string[] {
  const p = parseJson(v);
  const xs = Array.isArray(p) ? p : typeof p === "string" ? p.split(/[\s,;]+/) : [];
  const out: string[] = [];
  for (const x of xs) { const s = normalizeTicker(typeof x === "string" ? x : isObj(x) ? x.symbol : null); if (s && !out.includes(s)) out.push(s); }
  return out;
}

const withConfidence = (m: Row): Row => (m.confidence === undefined || m.confidence === null ? m : { ...m, confidence: normalizeConfidence(m.confidence) });

export function toBrief(r: Row): Brief {
  const date = r.date ?? r.brief_date;
  const metrics = parseJson(r.metrics);
  return {
    id: r.id === null || r.id === undefined ? null : Number(r.id),
    date: date instanceof Date ? date.toISOString().slice(0, 10) : String(date ?? "").slice(0, 10),
    type: isBriefType(r.type) ? r.type : "pre_market",
    title: String(r.title ?? ""), regime: humanizeLabel(str(r.regime)) || null, summary: String(r.summary ?? ""),
    bullets: normalizeList(r.bullets), focus_symbols: normalizeSymbols(r.focus_symbols),
    metrics: isObj(metrics) ? withConfidence(metrics) : {}, lessons: normalizeList(r.lessons),
    source: str(r.source) ?? "brokerage_manager", created_at: iso(r.created_at), updated_at: iso(r.updated_at),
  };
}

export type BriefInput = Omit<Brief, "id" | "created_at" | "updated_at">;

/** Validates an ingest body. Returns an error string on failure. */
export function parseBriefBody(b: Row, now = new Date()): BriefInput | string {
  const date = b.date === undefined || b.date === null || b.date === "" ? todayEt(now) : b.date;
  if (!isDate(date)) return "date must be YYYY-MM-DD";
  if (!isBriefType(b.type)) return "type must be pre_market or post_close";
  const metrics = parseJson(b.metrics ?? {});
  if (!isObj(metrics)) return "metrics must be an object";
  const title = str(b.title) ?? (b.type === "pre_market" ? "Pre-Market Game Plan" : "Post-Close Replay");
  return { date, type: b.type, title, regime: str(b.regime), summary: typeof b.summary === "string" ? b.summary.trim() : "",
    bullets: normalizeList(b.bullets), focus_symbols: normalizeSymbols(b.focus_symbols), metrics,
    lessons: normalizeList(b.lessons), source: str(b.source) ?? "brokerage_manager" };
}


export async function upsertBrief(x: BriefInput): Promise<Brief> {
  await ensureBriefsSchema();
  const rows = (await sql()`
    INSERT INTO daily_briefs (brief_date, type, title, regime, summary, bullets, focus_symbols, metrics, lessons, source, updated_at)
    VALUES (${x.date}::date, ${x.type}, ${x.title}, ${x.regime}, ${x.summary}, ${JSON.stringify(x.bullets)}::jsonb,
      ${JSON.stringify(x.focus_symbols)}::jsonb, ${JSON.stringify(x.metrics)}::jsonb, ${JSON.stringify(x.lessons)}::jsonb, ${x.source}, now())
    ON CONFLICT (brief_date, type) DO UPDATE SET title = EXCLUDED.title, regime = EXCLUDED.regime, summary = EXCLUDED.summary,
      bullets = EXCLUDED.bullets, focus_symbols = EXCLUDED.focus_symbols, metrics = EXCLUDED.metrics, lessons = EXCLUDED.lessons,
      source = EXCLUDED.source, updated_at = now()
    RETURNING id, brief_date::text AS date, type, title, regime, summary, bullets, focus_symbols, metrics, lessons, source, created_at, updated_at`) as Row[];
  return toBrief(rows?.[0] ?? { ...x, id: null });
}

/** Latest pre-market / post-close plus recent history (newest first). */
export async function loadBriefs(opts: { date?: string | null; type?: BriefType | null; limit?: number } = {}) {
  await ensureBriefsSchema();
  const db = sql();
  const date = opts.date ?? null, type = opts.type ?? null;
  const limit = Math.min(Math.max(Math.trunc(opts.limit ?? 14) || 14, 1), 60);
  const [list, pre, post] = (await Promise.all([
    db`SELECT id, brief_date::text AS date, type, title, regime, summary, bullets, focus_symbols, metrics, lessons, source, created_at, updated_at
      FROM daily_briefs WHERE (${date}::date IS NULL OR brief_date = ${date}::date) AND (${type}::text IS NULL OR type = ${type})
      ORDER BY brief_date DESC, type DESC LIMIT ${limit}`,
    db`SELECT id, brief_date::text AS date, type, title, regime, summary, bullets, focus_symbols, metrics, lessons, source, created_at, updated_at
      FROM daily_briefs WHERE type = 'pre_market' AND (${date}::date IS NULL OR brief_date <= ${date}::date)
      ORDER BY brief_date DESC LIMIT 1`,
    db`SELECT id, brief_date::text AS date, type, title, regime, summary, bullets, focus_symbols, metrics, lessons, source, created_at, updated_at
      FROM daily_briefs WHERE type = 'post_close' AND (${date}::date IS NULL OR brief_date <= ${date}::date)
      ORDER BY brief_date DESC LIMIT 1`,
  ])) as Row[][];
  const briefs = (list ?? []).map(toBrief);
  const pick = (rows: Row[] | undefined, t: BriefType) => (rows?.[0] ? toBrief(rows[0]) : briefs.find((b) => b.type === t) ?? null);
  return { latest_pre_market: pick(pre, "pre_market"), latest_post_close: pick(post, "post_close"), briefs };
}
