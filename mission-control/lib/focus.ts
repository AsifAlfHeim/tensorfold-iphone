import { isObj, num, str, ts } from "./http";
import { humanizeLabel, normalizeConfidence } from "./marketFields";

export const FOCUS_SOURCES = ["watcher", "brokerage_manager"] as const;
export const FOCUS_DIRECTIONS = ["bullish", "bearish", "neutral", "volatile"] as const;
export const FOCUS_DAY_TYPES = ["Calm/Range", "Trend/Catalyst", "Mixed"] as const;
export const LEVEL_KEYS = ["vwap", "orb_high", "orb_low", "support", "resistance"] as const;
export const STALE_HOURS = 24;

export type FocusSource = (typeof FOCUS_SOURCES)[number];
export type FocusDirection = (typeof FOCUS_DIRECTIONS)[number];
export type FocusDayType = (typeof FOCUS_DAY_TYPES)[number];
export type FocusLevels = Partial<Record<(typeof LEVEL_KEYS)[number], number | null>>;
export type FocusItem = {
  symbol: string; price: number | null; change_pct: number | null; catalyst: string;
  predicted_direction: FocusDirection; confidence: number | null; day_type_fit: FocusDayType;
  levels: FocusLevels; playbook_strategy: string; source: FocusSource; notes: string; updated_at: string;
  /** Set on reads when the item is older than STALE_HOURS: its levels and catalyst belong to an earlier session. */
  stale?: boolean;
};

const oneOf = <T extends string>(list: readonly T[], v: unknown): T | null =>
  typeof v === "string" && (list as readonly string[]).includes(v) ? (v as T) : null;

/** Validates one FocusItemInput. Returns a normalized item or an error string. */
export function parseFocusItem(raw: unknown, i: number, fallbackSource?: FocusSource | null): FocusItem | string {
  const at = `items[${i}]`;
  if (!isObj(raw)) return `${at} must be an object`;
  const symbol = str(raw.symbol)?.toUpperCase();
  if (!symbol || !/^[A-Z0-9.^\-]{1,12}$/.test(symbol)) return `${at}.symbol required`;
  const source = raw.source === undefined || raw.source === null ? fallbackSource ?? null : oneOf(FOCUS_SOURCES, raw.source);
  if (!source) return `${at}.source must be watcher|brokerage_manager`;
  const numOrNull = (k: string): number | null | string => {
    const v = raw[k];
    if (v === undefined || v === null || v === "") return null;
    const n = num(v);
    return n === null ? `${at}.${k} must be a number or null` : n;
  };
  const price = numOrNull("price"); if (typeof price === "string") return price;
  const change = numOrNull("change_pct"); if (typeof change === "string") return change;
  let conf = numOrNull("confidence"); if (typeof conf === "string") return conf;
  if (conf !== null) {
    if (conf < 0 || conf > 100) return `${at}.confidence must be 0..1 or 0..100`;
    conf = normalizeConfidence(conf); // stored as whole percent
  }
  const dir = raw.predicted_direction === undefined ? "neutral" : oneOf(FOCUS_DIRECTIONS, raw.predicted_direction);
  if (!dir) return `${at}.predicted_direction must be bullish|bearish|neutral|volatile`;
  const day = raw.day_type_fit === undefined ? "Mixed" : oneOf(FOCUS_DAY_TYPES, humanizeLabel(raw.day_type_fit));
  if (!day) return `${at}.day_type_fit must be Calm/Range|Trend/Catalyst|Mixed`;
  if (raw.levels !== undefined && raw.levels !== null && !isObj(raw.levels)) return `${at}.levels must be an object`;
  const levels: FocusLevels = {};
  const lv = isObj(raw.levels) ? raw.levels : {};
  for (const k of LEVEL_KEYS) {
    const v = lv[k];
    if (v === undefined || v === null || v === "") { levels[k] = null; continue; }
    const n = num(v);
    if (n === null) return `${at}.levels.${k} must be a number or null`;
    levels[k] = n;
  }
  const text = (k: string) => (typeof raw[k] === "string" ? (raw[k] as string).trim() : "");
  return {
    symbol, price, change_pct: change, catalyst: text("catalyst"), predicted_direction: dir, confidence: conf,
    day_type_fit: day, levels, playbook_strategy: text("playbook_strategy"), source, notes: text("notes"),
    updated_at: ts(raw.updated_at) ?? new Date().toISOString(),
  };
}

export type FocusBody = {
  items: FocusItem[]; replace_source: FocusSource | null; clear_stale: boolean;
};

/** Parses POST /api/focus: { items?: [], item?: {}, replace_source?, clear_stale? }. */
export function parseFocusBody(b: Record<string, unknown>): FocusBody | string {
  if (b.items !== undefined && !Array.isArray(b.items)) return "items must be an array";
  if (b.item !== undefined && !isObj(b.item)) return "item must be an object";
  const raws = [...((b.items as unknown[]) ?? []), ...(b.item !== undefined ? [b.item] : [])];
  const replace = b.replace_source === undefined || b.replace_source === null ? null : oneOf(FOCUS_SOURCES, b.replace_source);
  if (b.replace_source !== undefined && b.replace_source !== null && !replace) return "replace_source must be watcher|brokerage_manager";
  if (b.clear_stale !== undefined && typeof b.clear_stale !== "boolean") return "clear_stale must be a boolean";
  if (!raws.length && !replace && b.clear_stale !== true) return "items or item required";
  const items: FocusItem[] = [];
  for (let i = 0; i < raws.length; i++) {
    const it = parseFocusItem(raws[i], i, replace);
    if (typeof it === "string") return it;
    if (replace && it.source !== replace) return `items[${i}].source must match replace_source`;
    items.push(it);
  }
  return { items, replace_source: replace, clear_stale: b.clear_stale === true };
}

const rank = (r: { source?: unknown; symbol?: unknown }) =>
  (r.source === "brokerage_manager" ? 0 : 2) + (r.symbol === "SPY" || r.symbol === "QQQ" ? 0 : 1);

/** brokerage_manager first, SPY/QQQ prioritized, then newest first. */
export function orderFocus<T extends { source?: unknown; symbol?: unknown; updated_at?: unknown }>(rows: T[]): T[] {
  const t = (v: unknown) => (v ? new Date(v as string).getTime() || 0 : 0);
  return [...rows].sort((a, b) => rank(a) - rank(b) ||
    (a.symbol === "SPY" ? 0 : a.symbol === "QQQ" ? 1 : 2) - (b.symbol === "SPY" ? 0 : b.symbol === "QQQ" ? 1 : 2) ||
    t(b.updated_at) - t(a.updated_at));
}

/** Normalizes a DB row into the FocusItem contract. */
export function toFocusItem(r: Record<string, any>): FocusItem {
  const lv = isObj(r.levels) ? r.levels : {};
  const levels: FocusLevels = {};
  for (const k of LEVEL_KEYS) levels[k] = num(lv[k]);
  return {
    symbol: String(r.symbol), price: num(r.price), change_pct: num(r.change_pct), catalyst: r.catalyst ?? "",
    predicted_direction: oneOf(FOCUS_DIRECTIONS, r.predicted_direction) ?? "neutral", confidence: normalizeConfidence(r.confidence),
    day_type_fit: oneOf(FOCUS_DAY_TYPES, humanizeLabel(r.day_type_fit)) ?? "Mixed", levels, playbook_strategy: r.playbook_strategy ?? "",
    source: oneOf(FOCUS_SOURCES, r.source) ?? "watcher", notes: r.notes ?? "",
    updated_at: r.updated_at ? new Date(r.updated_at).toISOString() : new Date(0).toISOString(),
    stale: !r.updated_at || Date.now() - new Date(r.updated_at).getTime() > STALE_HOURS * 3600_000,
  };
}
