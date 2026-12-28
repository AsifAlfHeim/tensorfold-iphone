import { isOptionalStandbyMachine } from "@/lib/aiFleet";
import { sql } from "./db";

export const BLOTTER_CATEGORIES = ["trades", "signals", "alerts", "system"] as const;
export type BlotterCategory = (typeof BLOTTER_CATEGORIES)[number];
export type Severity = "info" | "success" | "warn" | "critical";
export type BlotterEvent = { id: string; timestamp: string; category: BlotterCategory; severity: Severity; symbol?: string; title: string; detail: string; source: string; pnl_usd?: number };
type Row = Record<string, any>;
const iso = (v: unknown) => { const t = v instanceof Date ? v.getTime() : Date.parse(String(v ?? "")); return Number.isFinite(t) ? new Date(t).toISOString() : null; };
const n = (v: unknown) => (v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
const usd = (v: number) => `${v < 0 ? "-" : ""}$${Math.abs(v).toFixed(2)}`;

export function parseBlotterQuery(u: URL): { category: BlotterCategory | "all"; limit: number } | string {
  const c = (u.searchParams.get("category") ?? "all").toLowerCase();
  if (c !== "all" && !(BLOTTER_CATEGORIES as readonly string[]).includes(c)) return "category must be all|trades|signals|alerts|system";
  const l = Number(u.searchParams.get("limit") ?? 60);
  return { category: c as BlotterCategory | "all", limit: Number.isFinite(l) ? Math.max(1, Math.min(200, Math.floor(l))) : 60 };
}

export function tradeEvents(rows: Row[]): BlotterEvent[] {
  const out: BlotterEvent[] = [];
  for (const r of rows) {
    if (!r?.id) continue;
    const sym = String(r.symbol ?? "").toUpperCase() || undefined, strat = r.strategy ? ` · ${r.strategy}` : "";
    const o = iso(r.opened_at); if (o) out.push({ id: `trade:${r.id}:open`, timestamp: o, category: "trades", severity: "info", symbol: sym, title: `Opened ${sym ?? ""} ${r.side ?? ""}`.trim(), detail: `${n(r.qty) ?? "?"} @ ${n(r.entry_price) ?? "?"}${strat}`, source: "portfolio_trades" });
    const c = iso(r.closed_at), pnl = n(r.pnl);
    if (c) out.push({ id: `trade:${r.id}:close`, timestamp: c, category: "trades", severity: pnl == null ? "info" : pnl >= 0 ? "success" : "warn", symbol: sym, title: `Closed ${sym ?? ""}${pnl == null ? "" : ` ${pnl >= 0 ? "+" : ""}${usd(pnl)}`}`, detail: `${r.outcome ?? "closed"} · exit ${n(r.exit_price) ?? "?"}${strat}`, source: "portfolio_trades", ...(pnl == null ? {} : { pnl_usd: pnl }) });
  }
  return out;
}
export const decisionEvents = (rows: Row[]): BlotterEvent[] => rows.filter((r) => r?.id && iso(r.timestamp)).map((r) => ({
  id: `decision:${r.id}`, timestamp: iso(r.timestamp)!, category: "signals", severity: r.action === "skip" ? "info" : r.action === "exit" ? "success" : "info",
  symbol: String(r.symbol ?? "").toUpperCase() || undefined, title: `${String(r.action ?? "signal").toUpperCase()} ${String(r.symbol ?? "").toUpperCase()}`.trim(),
  detail: [r.strategy, r.rationale].filter(Boolean).join(" · ").slice(0, 240), source: "trade_decisions",
}));
export const priceAlertEvents = (rows: Row[]): BlotterEvent[] => rows.filter((r) => r?.id && iso(r.triggered_at)).map((r) => ({
  id: `price-alert:${r.id}`, timestamp: iso(r.triggered_at)!, category: "alerts", severity: "warn", symbol: String(r.symbol ?? "").toUpperCase() || undefined,
  title: `${String(r.symbol ?? "").toUpperCase()} ${r.direction ?? "crossed"} ${n(r.target_price) ?? ""}`.trim(), detail: r.label ?? r.note ?? `Triggered at ${n(r.triggered_price) ?? "?"}`, source: "price_alerts",
}));
export const fleetAlertEvents = (rows: Row[]): BlotterEvent[] => rows.filter((r) => r?.alert_key && iso(r.last_alerted_at)).map((r) => {
  const s = String(r.last_status ?? "");
  return { id: `fleet:${r.alert_key}:${iso(r.last_alerted_at)}`, timestamp: iso(r.last_alerted_at)!, category: "alerts", severity: /exhaust|error|expired|critical/i.test(s) ? "critical" : /low|stale|warn/i.test(s) ? "warn" : "info",
    title: `AI fleet · ${r.alert_key}`, detail: `Status ${s || "unknown"}`, source: "ai_fleet_alert_state" };
});
export const cashflowEvents = (rows: Row[]): BlotterEvent[] => rows.filter((r) => r?.id != null && iso(r.occurred_at)).map((r) => {
  const a = Math.abs(n(r.amount) ?? 0), w = r.flow_type === "withdrawal";
  return { id: `cashflow:${r.id}`, timestamp: iso(r.occurred_at)!, category: "system", severity: "info", title: `${w ? "Withdrawal" : "Deposit"} ${usd(w ? -a : a)}`, detail: r.note || "Cash flow logged", source: "portfolio_cashflows" };
});
export const heartbeatEvents = (rows: Row[], now = new Date()): BlotterEvent[] => rows.filter((r) => r?.machine_id && iso(r.last_seen)).map((r) => {
  const age = (now.getTime() - Date.parse(iso(r.last_seen)!)) / 60000;
  // Optional standby machines (PROLED) that are silent read as "Standby" (info), never a warning.
  const resting = age > 10 && isOptionalStandbyMachine(r.machine_id);
  return { id: `hb:${r.machine_id}:${iso(r.last_seen)}`, timestamp: iso(r.last_seen)!, category: "system", severity: age > 10 && !resting ? "warn" : "info",
    title: `${r.machine_id} heartbeat${r.is_leader ? " · leader" : ""}`, detail: resting ? `Standby · silent ${Math.round(age)}m` : age > 10 ? `Silent ${Math.round(age)}m` : "Watcher healthy", source: "machine_heartbeats" };
});

export function buildBlotter(groups: BlotterEvent[][], category: BlotterCategory | "all", limit: number, now = new Date()) {
  const all = groups.flat().sort((a, b) => Date.parse(b.timestamp) - Date.parse(a.timestamp) || a.id.localeCompare(b.id));
  const counts = { all: all.length, trades: 0, signals: 0, alerts: 0, system: 0 };
  for (const e of all) counts[e.category]++;
  return { generated_at: now.toISOString(), category, counts, events: (category === "all" ? all : all.filter((e) => e.category === category)).slice(0, limit) };
}

export async function loadBlotter(category: BlotterCategory | "all", limit: number) {
  const db = sql();
  const safe = (p: Promise<unknown>) => p.then((r) => (Array.isArray(r) ? (r as Row[]) : [])).catch(() => [] as Row[]);
  const [t, d, pa, fa, cf, hb] = await Promise.all([
    safe(db`SELECT id, symbol, strategy, side, qty, entry_price, exit_price, pnl, outcome, opened_at, closed_at FROM portfolio_trades ORDER BY COALESCE(closed_at, opened_at, updated_at) DESC LIMIT 200`),
    safe(db`SELECT id, timestamp, symbol, action, strategy, rationale FROM trade_decisions ORDER BY timestamp DESC LIMIT 200`),
    safe(db`SELECT id, symbol, target_price, direction, label, note, triggered_at, triggered_price FROM price_alerts WHERE triggered_at IS NOT NULL ORDER BY triggered_at DESC LIMIT 100`),
    safe(db`SELECT alert_key, last_status, last_alerted_at FROM ai_fleet_alert_state ORDER BY last_alerted_at DESC LIMIT 100`),
    safe(db`SELECT id, occurred_at, amount, flow_type, note FROM portfolio_cashflows ORDER BY occurred_at DESC LIMIT 100`),
    safe(db`SELECT machine_id, is_leader, last_seen FROM machine_heartbeats`),
  ]);
  return buildBlotter([tradeEvents(t), decisionEvents(d), priceAlertEvents(pa), fleetAlertEvents(fa), cashflowEvents(cf), heartbeatEvents(hb)], category, limit);
}
