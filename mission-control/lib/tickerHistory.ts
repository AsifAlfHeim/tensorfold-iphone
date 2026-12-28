import { sql } from "./db";

export type AssetClass = "stock" | "etf" | "option" | "multi_leg" | "crypto";
export type HistoryEventType = "viewed" | "traded";
export type OptionLegSummary = { side: string; option_type: string; strike: number; expiry?: string; qty?: number };
export type TickerHistoryEntry = {
  id: number; symbol: string; asset_class: AssetClass; event_type: HistoryEventType; display_label: string;
  legs: OptionLegSummary[] | null; price: number | null; source: string; created_at: string;
};
export type RecordInput = {
  symbol: string; asset_class?: AssetClass | null; event_type?: HistoryEventType | null; display_label?: string | null;
  legs?: OptionLegSummary[] | null; price?: number | null; source?: string | null; isOption?: boolean;
};

export const HISTORY_CAP = 100;
export const DEDUPE_MINUTES = 5;
export const ASSET_CLASSES: AssetClass[] = ["stock", "etf", "option", "multi_leg", "crypto"];
export const EVENT_TYPES: HistoryEventType[] = ["viewed", "traded"];
export const ASSET_FILTERS = ["all", ...ASSET_CLASSES, "options", "equities"] as const;
export const EVENT_FILTERS = ["all", ...EVENT_TYPES] as const;
export type AssetFilter = (typeof ASSET_FILTERS)[number];
export type EventFilter = (typeof EVENT_FILTERS)[number];

export const ETFS = new Set(["SPY", "QQQ", "IWM", "DIA", "VIX", "XLK", "XLF", "XLE", "XLV", "XLY", "XLP", "XLI", "XLU", "XLB", "XLRE", "XLC",
  "SMH", "SOXX", "SOXL", "SOXS", "TQQQ", "SQQQ", "SPXL", "SPXS", "UPRO", "SPXU", "UVXY", "VXX", "SVXY", "TLT", "IEF", "SHY", "HYG", "LQD",
  "GLD", "SLV", "USO", "UNG", "GDX", "GDXJ", "ARKK", "VOO", "VTI", "IVV", "EEM", "EFA", "FXI", "KRE", "XBI", "IBB", "TNA", "TZA", "QQQM", "BITO", "IBIT", "FBTC"]);
export const CRYPTO = new Set(["BTC", "ETH", "SOL", "DOGE", "XRP", "ADA", "AVAX", "LTC", "DOT", "LINK", "MATIC", "BNB", "SHIB", "BCH", "XLM"]);
const OCC_RE = /^[A-Z.]{1,6}\s*\d{6}[CP]\d{8}$/;

export function inferAssetClass(symbol: string, opts: { legs?: unknown[] | null; isOption?: boolean; instrumentType?: string | null } = {}): AssetClass {
  const s = String(symbol ?? "").trim().toUpperCase().replace(/^\^/, "");
  if ((opts.legs?.length ?? 0) >= 2 || opts.instrumentType === "multi_leg_option") return "multi_leg";
  if (opts.isOption || opts.instrumentType === "option" || OCC_RE.test(s) || (opts.legs?.length ?? 0) === 1) return "option";
  const base = s.replace(/[-/]?(USD|USDT|USDC)$/, "");
  if (CRYPTO.has(s) || (base !== s && CRYPTO.has(base)) || /-USD$/.test(s)) return "crypto";
  if (ETFS.has(s)) return "etf";
  return "stock";
}

export const normalizeHistorySymbol = (v: unknown): string | null => {
  const s = typeof v === "string" ? v.trim().toUpperCase() : "";
  return s && s.length <= 64 && /^[A-Z0-9^][A-Z0-9 .\-/^·:]*$/.test(s) ? s : null;
};

export function summarizeLegs(legs: unknown): OptionLegSummary[] | null {
  if (!Array.isArray(legs) || !legs.length) return null;
  const out = legs.filter((l) => l && typeof l === "object").map((l: any) => ({
    side: String(l.side ?? ""), option_type: String(l.option_type ?? l.type ?? l.right ?? ""), strike: Number(l.strike),
    ...(l.expiry || l.expiration ? { expiry: String(l.expiry ?? l.expiration) } : {}),
    ...(Number.isFinite(Number(l.qty)) && l.qty !== null && l.qty !== undefined ? { qty: Number(l.qty) } : {}),
  })).filter((l) => Number.isFinite(l.strike));
  return out.length ? out : null;
}

export function defaultLabel(symbol: string, asset: AssetClass, legs: OptionLegSummary[] | null, strategy?: string | null): string {
  if (strategy) return `${symbol} ${strategy}`;
  if (!legs?.length || (asset !== "option" && asset !== "multi_leg")) return symbol;
  return `${symbol} ${legs.map((l) => `${l.strike}${l.option_type.charAt(0).toUpperCase()}`).join("/")}${legs[0].expiry ? ` ${legs[0].expiry}` : ""}`;
}

export const toEntry = (r: Record<string, unknown>): TickerHistoryEntry => ({
  id: Number(r.id), symbol: String(r.symbol), asset_class: String(r.asset_class ?? "stock") as AssetClass,
  event_type: String(r.event_type ?? "viewed") as HistoryEventType, display_label: String(r.display_label ?? ""),
  legs: (typeof r.legs === "string" ? (() => { try { return JSON.parse(r.legs as string); } catch { return null; } })() : (r.legs as OptionLegSummary[] | null)) ?? null,
  price: r.price === null || r.price === undefined || !Number.isFinite(Number(r.price)) ? null : Number(r.price),
  source: String(r.source ?? "web"), created_at: r.created_at ? new Date(r.created_at as string).toISOString() : new Date().toISOString(),
});

/** Inserts (or dedupes within 5 minutes) and prunes to the latest 100 rows. */
export async function recordTickerHistory(input: RecordInput): Promise<TickerHistoryEntry & { deduped: boolean }> {
  const symbol = normalizeHistorySymbol(input.symbol);
  if (!symbol) throw new Error("invalid symbol");
  const legs = summarizeLegs(input.legs);
  const asset = input.asset_class && ASSET_CLASSES.includes(input.asset_class) ? input.asset_class : inferAssetClass(symbol, { legs, isOption: input.isOption });
  const event = input.event_type && EVENT_TYPES.includes(input.event_type) ? input.event_type : "viewed";
  const label = input.display_label?.trim() || defaultLabel(symbol, asset, legs);
  const price = input.price === null || input.price === undefined || !Number.isFinite(Number(input.price)) ? null : Number(input.price);
  const source = input.source?.trim() || "web";
  const db = sql();
  const recent = ((await db`SELECT * FROM ticker_history WHERE symbol = ${symbol} AND event_type = ${event} AND display_label = ${label}
    AND created_at > NOW() - (${DEDUPE_MINUTES} * INTERVAL '1 minute') ORDER BY created_at DESC, id DESC LIMIT 1`) ?? []) as Record<string, unknown>[];
  if (recent[0]) {
    const rows = ((await db`UPDATE ticker_history SET price = COALESCE(${price}, price), created_at = NOW() WHERE id = ${recent[0].id} RETURNING *`) ?? []) as Record<string, unknown>[];
    return { ...toEntry(rows[0] ?? recent[0]), deduped: true };
  }
  const rows = ((await db`INSERT INTO ticker_history (symbol, asset_class, event_type, display_label, legs, price, source)
    VALUES (${symbol}, ${asset}, ${event}, ${label}, ${legs ? JSON.stringify(legs) : null}::jsonb, ${price}, ${source}) RETURNING *`) ?? []) as Record<string, unknown>[];
  await pruneTickerHistory();
  return { ...toEntry(rows[0] ?? { id: 0, symbol, asset_class: asset, event_type: event, display_label: label, legs, price, source }), deduped: false };
}

export const pruneTickerHistory = () =>
  sql()`DELETE FROM ticker_history WHERE id NOT IN (SELECT id FROM ticker_history ORDER BY created_at DESC, id DESC LIMIT ${HISTORY_CAP})`;

/** Best-effort wrapper: never throws. */
export async function safeRecord(inputs: RecordInput[]): Promise<number> {
  let n = 0;
  if (!inputs.length) return 0;
  try { const { ensureTickerHistorySchema } = await import("./migrate"); await ensureTickerHistorySchema(); } catch { /* ignore */ }
  for (const i of inputs) { try { await recordTickerHistory(i); n++; } catch (e) { console.error("[history]", e instanceof Error ? e.message : e); } }
  return n;
}

/** Resolves asset filter to the concrete classes it covers (null = all). */
export function assetFilterClasses(f: string | null | undefined): AssetClass[] | null {
  switch (f ?? "all") {
    case "all": return null;
    case "options": return ["option", "multi_leg"];
    case "equities": return ["stock", "etf"];
    default: return ASSET_CLASSES.includes(f as AssetClass) ? [f as AssetClass] : null;
  }
}

export async function listTickerHistory(opts: { eventType?: string | null; assetClass?: string | null; limit?: number | null } = {}) {
  const ev = opts.eventType && opts.eventType !== "all" && EVENT_TYPES.includes(opts.eventType as HistoryEventType) ? opts.eventType : null;
  const classes = assetFilterClasses(opts.assetClass);
  const limit = Math.max(1, Math.min(HISTORY_CAP, Math.floor(Number(opts.limit) || HISTORY_CAP)));
  const db = sql();
  const rows = ((await db`SELECT * FROM ticker_history WHERE (${ev}::text IS NULL OR event_type = ${ev})
    AND (${classes}::text[] IS NULL OR asset_class = ANY(${classes}::text[])) ORDER BY created_at DESC, id DESC LIMIT ${limit}`) ?? []) as Record<string, unknown>[];
  const cnt = ((await db`SELECT COUNT(*)::int AS total FROM ticker_history WHERE (${ev}::text IS NULL OR event_type = ${ev})
    AND (${classes}::text[] IS NULL OR asset_class = ANY(${classes}::text[]))`) ?? []) as Record<string, unknown>[];
  const items = rows.map(toEntry);
  return { items, total: cnt[0]?.total !== undefined ? Number(cnt[0].total) : items.length };
}
