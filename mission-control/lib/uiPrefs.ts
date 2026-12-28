/** Round 7: persisted display preferences (density, section order/visibility, trade chimes). Client-safe. */
export const UI_PREFS_KEY = "alena.uiPrefs.v1";
export type Density = "compact" | "spacious";
export const SECTIONS = [
  { id: "positions", label: "Positions & risk", space: "Trade" }, { id: "briefs", label: "Daily briefs", space: "Trade" },
  { id: "control", label: "Daily control", space: "Trade" }, { id: "focus", label: "Focus", space: "Trade" },
  { id: "pf-live", label: "Portfolio live", space: "Portfolio" }, { id: "portfolio", label: "Portfolio", space: "Portfolio" }, { id: "analytics", label: "Weekly analytics", space: "Portfolio" }, { id: "blotter", label: "Desk blotter", space: "Portfolio" }, { id: "ladder", label: "Preservation ladder", space: "Portfolio" },
  { id: "feed", label: "Trade feed", space: "Portfolio" }, { id: "decisions", label: "Decision log", space: "Portfolio" }, { id: "recap", label: "Session recap", space: "Portfolio" },
  { id: "payoff", label: "Payoff lab", space: "Lab" }, { id: "scorecard", label: "Strategy scorecard", space: "Lab" }, { id: "shadow", label: "Shadow lab", space: "Lab" },
  { id: "watchlist", label: "Watchlist & history", space: "Watchlist" },
  { id: "market", label: "Market", space: "Market" }, { id: "news", label: "News & catalysts", space: "Market" },
  { id: "fleet", label: "Fleet", space: "Fleet" },
] as const;
export type SectionId = (typeof SECTIONS)[number]["id"];
export const SECTION_IDS = SECTIONS.map((s) => s.id) as SectionId[];
export type UiPrefs = { density: Density; order: SectionId[]; hidden: SectionId[]; chimes: boolean };
export const DEFAULT_PREFS: UiPrefs = { density: "spacious", order: [...SECTION_IDS], hidden: [], chimes: false };

const isId = (x: unknown): x is SectionId => SECTION_IDS.includes(x as SectionId);
/** Tolerant parse: unknown ids dropped, missing ids appended in default order, chimes default OFF. */
export function normalizePrefs(v: unknown): UiPrefs {
  const o = v && typeof v === "object" ? (v as Record<string, unknown>) : {};
  const order = [...new Set((Array.isArray(o.order) ? o.order : []).filter(isId))];
  for (const id of SECTION_IDS) if (!order.includes(id)) order.push(id);
  return { density: o.density === "compact" ? "compact" : "spacious", order, hidden: [...new Set((Array.isArray(o.hidden) ? o.hidden : []).filter(isId))], chimes: o.chimes === true };
}
export function readPrefs(store: Pick<Storage, "getItem"> | null = typeof localStorage === "undefined" ? null : localStorage): UiPrefs {
  try { return normalizePrefs(JSON.parse(store?.getItem(UI_PREFS_KEY) ?? "null")); } catch { return { ...DEFAULT_PREFS, order: [...SECTION_IDS] }; }
}
export function writePrefs(p: UiPrefs, store: Pick<Storage, "setItem"> | null = typeof localStorage === "undefined" ? null : localStorage) {
  try { store?.setItem(UI_PREFS_KEY, JSON.stringify(p)); } catch { /* private mode */ }
  if (typeof window !== "undefined") window.dispatchEvent(new CustomEvent(PREFS_EVENT, { detail: p }));
}
export const PREFS_EVENT = "alena:ui-prefs";

/** Moves a section one slot up (-1) or down (+1) within its own workspace; other spaces keep their positions. */
export function moveSection(p: UiPrefs, id: SectionId, dir: -1 | 1): UiPrefs {
  const space = SECTIONS.find((s) => s.id === id)?.space;
  const peers = p.order.filter((x) => SECTIONS.find((s) => s.id === x)?.space === space);
  const i = peers.indexOf(id), j = i + dir;
  if (i < 0 || j < 0 || j >= peers.length) return p;
  const order = [...p.order], a = order.indexOf(peers[i]), b = order.indexOf(peers[j]);
  [order[a], order[b]] = [order[b], order[a]];
  return { ...p, order };
}
export const toggleSection = (p: UiPrefs, id: SectionId): UiPrefs => ({ ...p, hidden: p.hidden.includes(id) ? p.hidden.filter((x) => x !== id) : [...p.hidden, id] });
export const resetLayout = (p: UiPrefs): UiPrefs => ({ ...p, order: [...SECTION_IDS], hidden: [] });
/** CSS applying order + visibility to `[data-section]` wrappers. */
export function prefsCss(p: UiPrefs): string {
  return p.order.map((id, i) => `[data-section="${id}"]{order:${i}${p.hidden.includes(id) ? ";display:none" : ""}}`).join("\n");
}
export function applyDensity(d: Density) { if (typeof document !== "undefined") document.documentElement.dataset.density = d; }
