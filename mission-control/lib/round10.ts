/** Round 10 client-safe helpers (Perplexity Pro quick wins). No DB imports. */
import { ageShort } from "./round7";
import { flatClock } from "./marketCalendar";
import type { ExpectedMove } from "./expectedMove";
import { CHAIN, LABEL, type MachineId } from "./failover";

// 1. Data-mode identity, separate from freshness.
export type DataMode = "demo" | "live";
/** Demo whenever the account/source says demo/sample/mock/fixture. */
export function dataModeOf(src: { mode?: unknown; source?: unknown; demo?: unknown; sample?: unknown } | null | undefined): DataMode {
  if (!src) return "demo";
  if (src.demo === true || src.sample === true) return "demo";
  return /demo|sample|mock|fixture|seed/i.test(`${src.mode ?? ""} ${src.source ?? ""}`) ? "demo" : "live";
}
export const STALE_MS = 120_000;
/** "DEMO · Updated 8s ago" / "LIVE · Updated 8s ago" / "LIVE · Stale 2m". Never green LIVE for demo data. */
export function dataModeBadge(mode: DataMode, updatedAt: string | number | Date | null | undefined, now = Date.now()) {
  const head = mode === "demo" ? "DEMO" : "LIVE";
  const t = updatedAt == null ? NaN : new Date(updatedAt).getTime();
  const age = Number.isFinite(t) ? now - t : null;
  const stale = age != null && age > STALE_MS;
  const fresh = age == null ? "No sync time" : stale ? `Stale ${ageShort(age)}` : `Updated ${ageShort(age)} ago`;
  const cls = mode === "demo" ? "demo" : stale ? "stale" : "live";
  return { mode: head, freshness: fresh, text: `${head} · ${fresh}`, cls, stale };
}
/** Unlimited trade counts: never a "/2" denominator. */
export const tradesTodayLabel = (count: unknown) => `Trades today: ${Math.max(0, Math.floor(Number(count) || 0))}`;

// 3. Authoritative risk summary.
export const DAILY_LOSS_PCT = 25;
export function riskSummary(i: { dayStartEquity: number | null; equity?: number | null; netPnl?: number | null; openStressLoss?: number | null }) {
  const start = Number(i.dayStartEquity);
  if (!(start > 0)) return null;
  const limit = start * DAILY_LOSS_PCT / 100;
  const floor = start - limit;
  const net = i.netPnl != null && Number.isFinite(Number(i.netPnl)) ? Number(i.netPnl) : i.equity != null ? Number(i.equity) - start : 0;
  const equity = start + net;
  const distance = Math.max(0, equity - floor);
  const stress = i.openStressLoss == null ? null : Math.abs(Number(i.openStressLoss));
  const stressExceedsBuffer = stress != null && stress > distance;
  return { dayStartEquity: start, limitUsd: limit, limitPct: DAILY_LOSS_PCT, floorUsd: floor, netPnl: net, distanceToFloor: distance,
    distancePct: limit > 0 ? (distance / limit) * 100 : 0, breached: equity <= floor, openStressLoss: stress, stressExceedsBuffer,
    stressNote: stress == null ? "Open-position stress loss unavailable" : stressExceedsBuffer ? "Stress loss exceeds remaining daily buffer" : "Stress loss within remaining daily buffer" };
}

/** 0DTE-only closeout: ET today-expiring positions must be flat by 3:20 PM ET; others are overnight eligible. */
const etDate = (d: Date) => d.toLocaleDateString("en-CA", { timeZone: "America/New_York" });
export function isZeroDte(p: { dte?: unknown; expiration?: unknown; expiry?: unknown; legs?: { expiration?: unknown }[] }, now: Date) {
  if (p.dte != null && p.dte !== "" && Number.isFinite(Number(p.dte))) return Number(p.dte) <= 0;
  const exp = String(p.expiration ?? p.expiry ?? p.legs?.[0]?.expiration ?? "").slice(0, 10);
  return !!exp && exp === etDate(now);
}
export function zeroDteCloseout(positions: Parameters<typeof isZeroDte>[0][], now: Date, opts?: { complete?: boolean; expectedCount?: number }) {
  const incomplete = opts?.complete === false || (positions.length === 0 && Number(opts?.expectedCount ?? 0) > 0);
  const due = positions.filter((p) => isZeroDte(p, now)).length;
  const swings = positions.length - due;
  const c = flatClock(now);
  const clock = c.seconds == null ? null : c.seconds === 0 ? "Be flat" : [Math.floor(c.seconds / 3600), Math.floor(c.seconds / 60) % 60, c.seconds % 60].map((x) => String(x).padStart(2, "0")).join(":");
  return { title: "0DTE Closeout", due, swings, clock, cutoff: c.cutoff,
    label: incomplete ? `0DTE Closeout · Position details unavailable (${c.cutoff})`
      : due ? `0DTE Closeout · ${due} due by ${c.cutoff}${clock ? ` · ${clock}` : ""}` : "No 0DTE due today",
    swingLabel: swings ? `${swings} overnight eligible` : "" };
}
export const RISK_PREF_NOTE = "Risk preference changes planning behavior only. The 25% daily equity-loss limit stays fixed.";

// 4. Portfolio sub-views.
export const PORTFOLIO_VIEWS = ["live", "analytics", "journal"] as const;
export type PortfolioView = (typeof PORTFOLIO_VIEWS)[number];
export const PORTFOLIO_VIEW_KEY = "alena:portfolio-view";
export const PORTFOLIO_VIEW_SECTIONS: Record<PortfolioView, string[]> = {
  live: ["pf-live"], analytics: ["portfolio", "milestones", "analytics", "ladder"], journal: ["blotter", "recap", "feed", "decisions"],
};
export function parsePortfolioView(v: unknown): PortfolioView {
  const s = String(v ?? "").toLowerCase().replace(/^.*[?&]view=/, "").split("&")[0];
  return (PORTFOLIO_VIEWS as readonly string[]).includes(s) ? (s as PortfolioView) : "live";
}
export const viewForSection = (id: string): PortfolioView | null =>
  PORTFOLIO_VIEWS.find((v) => PORTFOLIO_VIEW_SECTIONS[v].includes(id)) ?? null;
/** Deduplicate lifecycle events across trade feed/decisions/recap/blotter. */
export function dedupeEvents<T extends { id?: unknown; symbol?: unknown; kind?: unknown; action?: unknown; at?: unknown; created_at?: unknown }>(xs: T[]): T[] {
  const seen = new Set<string>();
  return xs.filter((x) => { const k = [x.symbol, x.kind ?? x.action, String(x.at ?? x.created_at ?? "").slice(0, 16)].join("|").toUpperCase(); if (seen.has(k)) return false; seen.add(k); return true; });
}
/** Lead with sample size: "1 closed · 100% win (small sample)". */
export function scorecardSampleLabel(closed: number, winPct: number | null) {
  const n = Math.max(0, Math.floor(closed));
  const w = winPct == null ? "" : ` · ${Math.round(winPct)}% win`;
  return `${n} closed${w}${n > 0 && n < 10 ? " (small sample)" : ""}`;
}

// 5. Market chart clarity.
export const confidenceLabel = (score: number) => `Confidence ${Math.round(score)}`;
export const CONFIDENCE_DEFINITION = "Setup confidence 0-100: weighted confluence of trend, VWAP, ORB, volume and volatility factors.";
export function priceLabels(quote: number | null | undefined, candleClose: number | null | undefined) {
  const q = Number(quote), c = Number(candleClose);
  if (q > 0 && c > 0 && Math.abs(q - c) >= 0.005) return [{ label: "Last quote", value: q }, { label: "Last candle close", value: c }];
  return q > 0 ? [{ label: "Last quote", value: q }] : c > 0 ? [{ label: "Last candle close", value: c }] : [];
}
export type ChartLayer = "price" | "vwap" | "position" | "nearestLevel" | "orb" | "sr" | "alerts" | "expectedMove";
export const DEFAULT_LAYERS: ChartLayer[] = ["price", "vwap", "position", "nearestLevel"];
export const OPTIONAL_LAYERS: ChartLayer[] = ["orb", "sr", "alerts", "expectedMove"];
export const SOURCE_LABEL: Record<string, string> = { "ATM IV": "ATM IV", "ATM Straddle": "ATM straddle", "VIX 1σ": "VIX estimate", "Est. HV": "HV estimate" };
/** "Expected move · To close · HV estimate · ±$4.10 (0.62%) · 1σ" */
export function expectedMoveLabel(m: ExpectedMove, horizon = "To close") {
  return `Expected move · ${horizon} · ${SOURCE_LABEL[m.source] ?? m.source} · ±$${m.move.toFixed(2)} (${m.pct.toFixed(2)}%) · 1σ`;
}
export const SPLIT_LAYOUTS = [1, 2, 4] as const;
export const splitLayoutLabel = (n: number) => `${n}-up`;
export const optionsHeading = (symbol: string | null | undefined) => (symbol ? `${symbol.toUpperCase()} options` : "All open positions");

// 6. Lone trailing grid card spans full width.
export const loneCardSpan = (index: number, count: number) => count % 2 === 1 && index === count - 1;

// 7. Equity auto-scale (milestones never in the domain).
export function equityDomain(values: number[], padFrac = 0.08): [number, number] | null {
  const v = values.filter((x) => Number.isFinite(x));
  if (!v.length) return null;
  let lo = Math.min(...v), hi = Math.max(...v);
  const pad = (hi - lo) * padFrac || Math.max(1, Math.abs(hi) * 0.02);
  lo -= pad; hi += pad;
  return [lo, hi];
}
export function milestoneStrip(equity: number | null, milestones: number[]) {
  const next = milestones.filter((m) => equity == null || m > equity).sort((a, b) => a - b)[0] ?? null;
  return { next, pct: next && equity != null && next > 0 ? Math.min(100, (equity / next) * 100) : null, offScale: true };
}

// 8. Polish.
/** Red only for trading-critical failures. */
export type Severity = "red" | "amber" | "green";
export function healthSeverity(issue: { tradingCritical?: boolean; degraded?: boolean; reauth?: boolean; maintenance?: boolean } | null): Severity {
  if (!issue) return "green";
  if (issue.tradingCritical) return "red";
  return issue.degraded || issue.reauth || issue.maintenance ? "amber" : "green";
}
/** "Active: Studio · Backup: PROLED · ROGSTER paused (gaming)" */
export function failoverCopy(states: Partial<Record<MachineId, string>>) {
  const active = CHAIN.find((m) => states[m] === "leader") ?? null;
  const backup = CHAIN.filter((m) => m !== active && states[m] === "standby").map((m) => LABEL[m]);
  const opt = CHAIN.find((m) => m === "proled" && m !== active && !backup.includes(LABEL[m]));
  const paused = CHAIN.filter((m) => states[m] === "gaming").map((m) => `${LABEL[m]} paused (gaming)`);
  const off = CHAIN.filter((m) => m !== "proled" && states[m] === "offline").map((m) => `${LABEL[m]} offline`);
  return [active ? `Active: ${LABEL[active]}` : "No active machine",
    backup.length ? `Backup: ${backup.join(", ")}` : opt ? `Backup: ${LABEL[opt]} (optional standby)` : "", ...paused, ...off].filter(Boolean).join(" · ");
}
export const REPORTING_PERIOD = "30d";
export const periodLabel = (k: string, period = REPORTING_PERIOD) => `${k} · ${period}`;
/** "15m · Underlying −0.64% · n=12" — the stored move is the underlying % move after the window. */
export function newsMoveLabel(window: string, movePct: number | null, sample?: number) {
  const m = movePct == null ? "" : ` · Underlying ${movePct >= 0 ? "+" : "−"}${Math.abs(movePct).toFixed(2)}%`;
  return `${window}${m}${sample != null ? ` · n=${sample}` : ""}`;
}
export const addToggleLabel = (open: boolean) => (open ? "Cancel" : "+ Add");
export const SEARCH_PLACEHOLDER = "Search ticker or contract";
export const historyPriceLabel = (row: { net_type?: unknown; legs?: unknown[]; instrument_type?: unknown }) => {
  const multi = Array.isArray(row.legs) && row.legs.length > 1;
  if (multi) return /credit/i.test(String(row.net_type ?? "")) ? "Credit" : "Debit";
  return /option/i.test(String(row.instrument_type ?? "")) ? "Mark" : "Last";
};
export const GREEKS_UNITS = { hour: "/hr (modeled session decay)", day: "/day (daily theta)" } as const;
