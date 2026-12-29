/** Fleet Manager port: shared contract types and pure logic (no I/O). */
import {
  HEARTBEAT_STALE_SECONDS, computeBestAvailableLane, computeEffectiveStatus, computeStaleMachineAlerts, isOptionalStandbyMachine,
  toAccount, type AiFleetAccount,
} from "./aiFleet";
import { isObj, num, str, todayEt, ts } from "./http";

// ---------------------------------------------------------------- contract types
export type RelayStatus = "connected" | "unconfigured" | "unreachable";
export type FleetSparkPoint = { date: string; total_cost_usd: number; total_units: number };
/** `by_account` holds cost in USD and sums to `cost_usd`; `units` are provider credits. */
export type FleetBurnDay = { date: string; cost_usd: number; units: number; by_account: Record<string, number> };
export type PacerStatus = "under" | "on_track" | "hot" | "critical";
export type FleetPacer = {
  account_id: string; display_name: string; provider: string; used_pct: number; expected_pct: number; delta_pct: number;
  status: PacerStatus; reset_at: string | null; hours_until_reset: number | null; projected_end_pct: number; usage_url: string | null;
};
export type LaneStatus = "running" | "idle" | "paused" | "blocked" | "error" | "completed";
export type FleetLane = {
  id: string; name: string; engine: string; model: string; repo: string; branch: string; machine: string; status: LaneStatus;
  task: string; started_at: string; updated_at: string; elapsed_sec: number; progress_pct: number; parent_id: string | null;
  depends_on: string[]; tokens_used: number; cost_usd: number; can_control: boolean;
};
export type LaneEventType = "started" | "progress" | "milestone" | "blocked" | "completed" | "control" | "error";
export type FleetLaneEvent = {
  id: string; lane_id: string; lane_name: string; event_type: LaneEventType; message: string; timestamp: string; machine: string;
};
export type FleetService = {
  id: string; name: string; kind: "service" | "routine"; machine: string; status: "healthy" | "degraded" | "standby" | "down";
  uptime_pct: number; last_run_at: string | null; next_run_at: string | null; detail: string;
};
export type TopologyNode = {
  id: string; label: string; role: "leader" | "standby" | "optional_standby" | "gaming" | "relay" | "down";
  status: "online" | "standby" | "gaming" | "offline"; ip_or_host: string; badges: string[];
  cpu_pct: number | null; ram_pct: number | null; gpu_pct: number | null; x: number; y: number;
};
export type TopologyLink = {
  id: string; from: string; to: string; label: string; kind: "tb5_rdma" | "tailscale" | "https_relay" | "lan";
  status: "active" | "standby" | "degraded" | "down"; bandwidth_gbps: number | null; latency_ms: number | null;
};
export type FleetTopology = { nodes: TopologyNode[]; links: TopologyLink[] };
export type FleetModel = {
  id: string; name: string; provider: string; location: "local" | "cloud"; host_or_account: string;
  status: "loaded" | "unloaded" | "available" | "rate_limited"; vram_gb: number | null; context_k: number | null;
  quantization: string | null; speed_tps: number | null;
};
export type AlertState = "active" | "acknowledged" | "snoozed";
export type FleetAlert = {
  key: string; severity: "critical" | "warning" | "info"; source: string; title: string; message: string; created_at: string;
  state: AlertState; snoozed_until: string | null;
};
export type FleetManagerSettings = {
  relay_url: string; relay_token_set: boolean; controls_enabled: boolean; lane_feed_url: string; lane_feed_poll_sec: number;
  account_tap_action: "details" | "usage_url" | "prefer_app"; desk_night_dimming: boolean; desk_dim_start_hour: number;
  desk_dim_end_hour: number; desk_burn_in_shift: boolean;
  alert_prefs: { mute_optional_standby: boolean; low_credit_threshold_usd: number; high_pace_threshold_pct: number; snooze_default_minutes: number };
};
export type ReviewStatus = "open" | "approved" | "needs_fix";
export type FleetReviewItem = {
  id: string; title: string; notes: string; status: ReviewStatus; image_a: string | null; image_b: string | null;
  annotations: unknown[]; created_at: string; updated_at: string;
};
export type FleetManagerStatusResponse = {
  generated_at: string; relay_configured: boolean; relay_url: string; relay_status: RelayStatus;
  overview: {
    active_lanes: number; blocked_lanes: number; total_lanes: number; healthy_services: number; total_services: number;
    active_alerts: number; best_lane: string | null; sparkline_7d: FleetSparkPoint[];
  };
  burn: { period_days: number; daily: FleetBurnDay[]; pacers: FleetPacer[] };
  lanes: FleetLane[]; lane_feed: FleetLaneEvent[]; services: FleetService[]; topology: FleetTopology; models: FleetModel[];
  alerts: FleetAlert[]; settings: FleetManagerSettings;
};
export type LaneAction = "pause" | "resume" | "restart";
export type FleetControlResponse = {
  ok: boolean; lane_id: string; action: string; forwarded_to_relay: boolean; status: string; message: string; recorded_at: string;
};
export type AlertAction = "acknowledge" | "snooze_1h" | "unsnooze";

// ---------------------------------------------------------------- inputs
export type FleetBeat = {
  machine_id: string; last_seen: string | Date | null; gaming_mode?: boolean | null; is_leader?: boolean | null;
  cpu_pct?: unknown; ram_pct?: unknown; gpu_pct?: unknown; uptime_seconds?: unknown; meta?: unknown;
};
export type FleetUsageRow = { account_id: string; usage_date: string | Date; spend_usd?: unknown; credits_used?: unknown; samples?: unknown };
export type AlertStateRow = { alert_key: string; state: string; snoozed_until: string | Date | null; updated_at: string | Date };
export type RelayMachine = { id: string; name: string; online: boolean; last_seen: string | null; gaming: boolean; paused: boolean; loaded: string[]; available: string[] };
export type RelayService = { id: string; label: string; state: string; percent: number | null; as_of: string | null; stale: boolean; note: string | null };
export type RelayAlert = Omit<FleetAlert, "state" | "snoozed_until">;
export type RelaySnapshot = {
  generated_at: string; machines: RelayMachine[]; lanes: FleetLane[]; accounts: AiFleetAccount[]; services: RelayService[]; alerts: RelayAlert[];
};
export type ControlLogRow = {
  id: string | number; lane_id: string; action: string; reason?: string | null; status: string; message: string; recorded_at: string | Date;
};
export type Result<T> = { ok: true; value: T } | { ok: false; error: string };

const HOUR = 3600_000, DAY = 86400_000;
const r1 = (n: number) => Math.round(n * 10) / 10;
const r4 = (n: number) => Math.round(n * 10000) / 10000;
const clamp = (n: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, n));
const isoOf = (v: string | Date | null | undefined): string | null => {
  if (v == null) return null;
  const d = new Date(v);
  return Number.isFinite(d.getTime()) ? d.toISOString() : null;
};
const objs = (v: unknown) => (Array.isArray(v) ? v.filter(isObj) : []);
const strs = (v: unknown) => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string" && !!x.trim()) : []);
const machineKey = (id: string) => id.trim().toLowerCase();
const LABELS: Record<string, string> = { studio: "Studio", rogster: "ROGSTER", proled: "PROLED", box: "Box", relay: "Fly relay" };
export const machineLabel = (id: string) => LABELS[machineKey(id)] ?? id;
export const isBeatFresh = (b: FleetBeat | undefined, now: Date) => {
  const at = isoOf(b?.last_seen);
  return !!at && now.getTime() - Date.parse(at) <= HEARTBEAT_STALE_SECONDS * 1000;
};

// ---------------------------------------------------------------- burn chart
/** Zero-filled, oldest-first daily burn ending on today's New York date. */
export function buildBurnDaily(rows: FleetUsageRow[], now: Date, days = 7): FleetBurnDay[] {
  const base = Date.parse(`${todayEt(now)}T12:00:00Z`);
  const out = Array.from({ length: days }, (_, i): FleetBurnDay => ({
    date: new Date(base - (days - 1 - i) * DAY).toISOString().slice(0, 10), cost_usd: 0, units: 0, by_account: {},
  }));
  const by = new Map(out.map((d) => [d.date, d]));
  for (const r of rows) {
    const day = by.get(r.usage_date instanceof Date ? r.usage_date.toISOString().slice(0, 10) : String(r.usage_date).slice(0, 10));
    if (!day) continue;
    const cost = Math.max(0, num(r.spend_usd) ?? 0);
    day.cost_usd = r4(day.cost_usd + cost);
    day.units = r4(day.units + Math.max(0, num(r.credits_used) ?? 0));
    if (cost) day.by_account[r.account_id] = r4((day.by_account[r.account_id] ?? 0) + cost);
  }
  return out;
}
export const toSparkline = (daily: FleetBurnDay[]): FleetSparkPoint[] =>
  daily.map((d) => ({ date: d.date, total_cost_usd: d.cost_usd, total_units: d.units }));

// ---------------------------------------------------------------- usage pacers
const USAGE_URLS: [RegExp, string][] = [
  [/claude|anthropic/, "https://claude.ai/settings/usage"],
  [/codex|openai|chatgpt/, "https://chatgpt.com/codex/settings/usage"],
  [/deepseek/, "https://platform.deepseek.com/usage"],
  [/perplexity/, "https://www.perplexity.ai/account/usage"],
];
export const usageUrlFor = (a: Pick<AiFleetAccount, "account_id" | "provider">) =>
  USAGE_URLS.find(([re]) => re.test(`${a.account_id} ${a.provider}`.toLowerCase()))?.[1] ?? null;

/** Quota window length from its label ("5h", "daily", "weekly", "monthly"); weekly when unlabelled. */
export function windowHours(name: string | null | undefined): number {
  const s = (name ?? "").toLowerCase();
  const m = s.match(/(\d+)[\s_-]*(h|d)(?![a-z])|(\d+)[\s_-]*(hour|day)/);
  if (m) return Number(m[1] ?? m[3]) * ((m[2] ?? m[4]).startsWith("h") ? 1 : 24) || 168;
  if (/five[\s_-]*hour|session/.test(s)) return 5;
  if (/month/.test(s)) return 720;
  if (/dai?ly|day/.test(s)) return 24;
  return 168;
}

/**
 * Compares used quota with the share of the window already elapsed. When the reset is unknown or already past, the
 * expected pace cannot be known, so the pacer reports its usage with zero delta instead of inventing a pace.
 */
export function computePacer(
  input: { used_pct: number; reset_at: string | null; window_hours?: number; high_pace_threshold_pct?: number }, now: Date,
): Pick<FleetPacer, "used_pct" | "expected_pct" | "delta_pct" | "status" | "reset_at" | "hours_until_reset" | "projected_end_pct"> {
  const used = clamp(input.used_pct, 0, 100), hours = input.window_hours ?? 168, threshold = input.high_pace_threshold_pct ?? 15;
  const reset = input.reset_at ? Date.parse(input.reset_at) : NaN;
  const left = Number.isFinite(reset) ? (reset - now.getTime()) / HOUR : null;
  if (left === null || left <= 0) {
    return { used_pct: r1(used), expected_pct: r1(used), delta_pct: 0, status: used >= 95 ? "critical" : "on_track",
      reset_at: Number.isFinite(reset) ? new Date(reset).toISOString() : null, hours_until_reset: left === null ? null : 0, projected_end_pct: r1(used) };
  }
  const elapsed = clamp((hours - left) / hours, 0, 1), expected = elapsed * 100, delta = used - expected;
  // Under 2% of the window elapsed, a straight-line projection is noise: floor the divisor.
  const projected = clamp(used / Math.max(elapsed, 0.02), used, 999);
  const status: PacerStatus = used >= 95 || (delta >= threshold * 2 && projected > 100) ? "critical"
    : delta >= threshold ? "hot" : delta <= -10 ? "under" : "on_track";
  return { used_pct: r1(used), expected_pct: r1(expected), delta_pct: r1(delta), status, reset_at: new Date(reset).toISOString(),
    hours_until_reset: r1(left), projected_end_pct: r1(projected) };
}

/** One pacer per quota account, preferring its weekly window. Pay-as-you-go accounts without a quota are skipped. */
export function buildPacers(accounts: AiFleetAccount[], now: Date, highPaceThresholdPct = 15): FleetPacer[] {
  const rank: Record<PacerStatus, number> = { critical: 0, hot: 1, on_track: 2, under: 3 };
  return accounts.flatMap((a): FleetPacer[] => {
    // Collector rows label windows with either `name` or `window`.
    const windows = objs(a.windows).map((w) => ({ name: str(w.name) ?? str(w.window), remaining: num(w.remaining_pct), reset: ts(w.resets_at) }));
    const weekly = windows.find((w) => w.name && w.remaining != null && windowHours(w.name) === 168 && /week|7/i.test(w.name));
    const remaining = weekly?.remaining ?? a.remaining_pct;
    if (remaining == null) return [];
    const p = computePacer({ used_pct: 100 - remaining, reset_at: weekly ? weekly.reset : a.resets_at,
      window_hours: windowHours(weekly?.name ?? a.primary_window), high_pace_threshold_pct: highPaceThresholdPct }, now);
    return [{ account_id: a.account_id, display_name: a.display_name, provider: a.provider, ...p, usage_url: usageUrlFor(a) }];
  }).sort((x, y) => rank[x.status] - rank[y.status] || y.delta_pct - x.delta_pct || x.account_id.localeCompare(y.account_id));
}

// ---------------------------------------------------------------- lanes
export function normalizeLaneStatus(v: unknown): LaneStatus {
  const s = String(v ?? "").trim().toLowerCase();
  if (["running", "active", "in_progress", "started"].includes(s)) return "running";
  if (["blocked", "waiting"].includes(s)) return "blocked";
  if (["error", "failed", "crashed"].includes(s)) return "error";
  if (["completed", "done", "success", "succeeded"].includes(s)) return "completed";
  return s === "paused" ? "paused" : "idle";
}

export type LaneFilter = { status?: string | null; machine?: string | null; engine?: string | null; q?: string | null };
export function filterLanes(lanes: FleetLane[], f: LaneFilter): FleetLane[] {
  const same = (a: string, b?: string | null) => !b || b === "all" || a.toLowerCase() === b.toLowerCase();
  const q = f.q?.trim().toLowerCase();
  return lanes.filter((l) => same(l.status, f.status) && same(l.machine, f.machine) && same(l.engine, f.engine)
    && (!q || [l.name, l.task, l.repo, l.branch, l.model].some((s) => s.toLowerCase().includes(q))));
}
export type LaneGroupKey = "machine" | "engine" | "status" | "repo" | "model";
export function groupLanes(lanes: FleetLane[], by: LaneGroupKey): { key: string; lanes: FleetLane[] }[] {
  const groups = new Map<string, FleetLane[]>();
  for (const l of lanes) {
    const key = l[by] || "unknown";
    groups.set(key, [...(groups.get(key) ?? []), l]);
  }
  return [...groups].map(([key, items]) => ({ key, lanes: items })).sort((a, b) => a.key.localeCompare(b.key));
}
const LANE_RANK: Record<LaneStatus, number> = { blocked: 0, error: 1, running: 2, paused: 3, idle: 4, completed: 5 };
export const sortLanes = (lanes: FleetLane[]) =>
  [...lanes].sort((a, b) => LANE_RANK[a.status] - LANE_RANK[b.status] || b.updated_at.localeCompare(a.updated_at) || a.id.localeCompare(b.id));

/** "45s", "12:05" (m:ss), "3:04:09" (h:mm:ss), "2d 3h". */
export function formatLaneClock(sec: number): string {
  const s = Number.isFinite(sec) ? Math.max(0, Math.floor(sec)) : 0;
  const pad = (n: number) => String(n).padStart(2, "0");
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}:${pad(s % 60)}`;
  if (s < 86400) return `${Math.floor(s / 3600)}:${pad(Math.floor((s % 3600) / 60))}:${pad(s % 60)}`;
  return `${Math.floor(s / 86400)}d ${Math.floor((s % 86400) / 3600)}h`;
}

export type LaneGraph = {
  nodes: { id: string; label: string; status: LaneStatus; depth: number }[];
  edges: { id: string; from: string; to: string; kind: "parent" | "dependency" }[];
};
/** Lane dependency graph. Edges to missing lanes and self-edges are dropped; depth stays finite even with cycles. */
export function buildLaneGraph(lanes: FleetLane[]): LaneGraph {
  const by = new Map(lanes.map((l) => [l.id, l]));
  const edges: LaneGraph["edges"] = [];
  const incoming = new Map<string, string[]>();
  const seen = new Set<string>();
  const add = (from: string, to: string, kind: "parent" | "dependency") => {
    const id = `${from}->${to}`;
    if (from === to || !by.has(from) || seen.has(id)) return;
    seen.add(id);
    edges.push({ id, from, to, kind });
    incoming.set(to, [...(incoming.get(to) ?? []), from]);
  };
  for (const l of by.values()) {
    if (l.parent_id) add(l.parent_id, l.id, "parent");
    for (const d of l.depends_on) add(d, l.id, "dependency");
  }
  const memo = new Map<string, number>(), visiting = new Set<string>();
  const depth = (id: string): number => {
    const hit = memo.get(id);
    if (hit !== undefined) return hit;
    if (visiting.has(id)) return 0;
    visiting.add(id);
    const d = Math.max(-1, ...(incoming.get(id) ?? []).map(depth)) + 1;
    visiting.delete(id);
    memo.set(id, d);
    return d;
  };
  return { nodes: [...by.values()].map((l) => ({ id: l.id, label: l.name, status: l.status, depth: depth(l.id) })), edges };
}

/** Fallback lanes when no relay is connected: Alena's own watcher processes, straight from heartbeats. Never controllable. */
export function buildWatcherLanes(beats: FleetBeat[], now: Date): FleetLane[] {
  return beats.map((b) => {
    const fresh = isBeatFresh(b, now), seen = isoOf(b.last_seen) ?? new Date(0).toISOString();
    const uptime = fresh ? Math.max(0, Math.round(num(b.uptime_seconds) ?? 0)) : 0, label = machineLabel(b.machine_id);
    const optional = isOptionalStandbyMachine(b.machine_id);
    const status: LaneStatus = !fresh ? (optional ? "idle" : "error") : b.gaming_mode ? "paused" : b.is_leader ? "running" : "idle";
    const task = !fresh ? (optional ? "Optional standby · asleep" : "Heartbeat stale")
      : b.gaming_mode ? "Yielding while gaming" : b.is_leader ? "Leading market watch" : "Standing by";
    return { id: `watcher-${machineKey(b.machine_id)}`, name: `${label} watcher`, engine: "watcher", model: "", repo: "alena", branch: "",
      machine: machineKey(b.machine_id), status, task, started_at: new Date(Date.parse(seen) - uptime * 1000).toISOString(), updated_at: seen,
      elapsed_sec: uptime, progress_pct: 0, parent_id: null, depends_on: [], tokens_used: 0, cost_usd: 0, can_control: false };
  });
}

// ---------------------------------------------------------------- relay + lane feed wire formats
/** Pocket Fleet `status.v1` snapshot -> contract shapes. Null when the document is not a v1 snapshot. */
export function parseRelaySnapshot(raw: unknown, now: Date, controlsEnabled = false): RelaySnapshot | null {
  if (!isObj(raw) || !Array.isArray(raw.machines) || !Array.isArray(raw.lanes)) return null;
  const at = ts(raw.generatedAt) ?? now.toISOString();
  const lanes = objs(raw.lanes).flatMap((l): FleetLane[] => {
    const id = str(l.id);
    if (!id) return [];
    const status = normalizeLaneStatus(l.status), started = ts(l.startedAt), job = str(l.job) ?? id;
    return [{ id, name: job, engine: str(l.engine) ?? "unknown", model: str(l.model) ?? "", repo: str(l.project) ?? "", branch: str(l.branch) ?? "",
      machine: str(l.host) ?? "", status, task: str(l.note) ?? job, started_at: started ?? at, updated_at: ts(l.updatedAt) ?? at,
      elapsed_sec: Math.max(0, Math.round(num(l.elapsedSec) ?? (started ? (Date.parse(at) - Date.parse(started)) / 1000 : 0))),
      progress_pct: clamp(num(l.progressPct) ?? (status === "completed" ? 100 : 0), 0, 100), parent_id: str(l.parentId), depends_on: strs(l.dependsOn),
      tokens_used: Math.max(0, num(l.tokensUsed) ?? 0), cost_usd: Math.max(0, num(l.costUSD) ?? 0), can_control: controlsEnabled && status !== "completed" }];
  });
  const machines = objs(raw.machines).flatMap((m): RelayMachine[] => {
    const id = str(m.id), models = isObj(m.models) ? m.models : {};
    return id ? [{ id, name: str(m.name) ?? id, online: m.online === true, last_seen: ts(m.lastSeen), gaming: m.gamingMode === true,
      paused: m.paused === true, loaded: strs(models.loaded), available: strs(models.available) }] : [];
  });
  const accounts = objs(raw.accounts).flatMap((a): AiFleetAccount[] => {
    const id = str(a.id);
    if (!id) return [];
    const windows = ([["5h", a.fiveHour], ["weekly", a.weekly]] as const).flatMap(([name, w]) => {
      const used = isObj(w) ? num(w.usedPercent) : null;
      return isObj(w) && used != null ? [{ name, remaining_pct: clamp(100 - used, 0, 100), resets_at: ts(w.resetsAt) }] : [];
    });
    const main = windows.at(-1);
    return [toAccount({ account_id: id, display_name: str(a.label) ?? id, provider: str(a.provider) ?? "unknown", status: a.stale === true ? "stale" : "ok",
      windows, primary_window: main?.name, remaining_pct: main?.remaining_pct, resets_at: main?.resets_at, balance_usd: num(a.balanceUsd),
      source: "relay", last_synced_at: ts(a.asOf) ?? at })];
  });
  const services = objs(raw.services).flatMap((s): RelayService[] => {
    const id = str(s.id);
    return id ? [{ id, label: str(s.label) ?? id, state: str(s.state) ?? "error", percent: num(s.percent), as_of: ts(s.asOf), stale: s.stale === true, note: str(s.note) }] : [];
  });
  const alerts = objs(raw.alerts).flatMap((a): RelayAlert[] => {
    const id = str(a.id);
    if (!id) return [];
    return [{ key: `relay:${id}`, severity: a.severity === "critical" || a.severity === "warning" ? a.severity : "info", source: str(a.source) ?? "relay",
      title: (str(a.code) ?? "Fleet alert").replace(/[_-]+/g, " "), message: str(a.message) ?? "", created_at: ts(a.since) ?? at }];
  });
  return { generated_at: at, machines, lanes, accounts, services, alerts };
}

/** `GET /api/lanes` envelope -> contract events, newest first. Null when the envelope is not recognizable. */
export function parseLaneFeed(raw: unknown): FleetLaneEvent[] | null {
  if (!isObj(raw) || !Array.isArray(raw.events)) return null;
  return objs(raw.events).flatMap((e): FleetLaneEvent[] => {
    const lane = str(e.lane_id), at = ts(e.updated_at);
    if (!lane || !at) return [];
    const machine = str(e.machine) ?? "", state = String(e.state ?? "").toLowerCase(), status = normalizeLaneStatus(state);
    const pct = num(e.pct), waiting = str(e.waiting_on), name = str(e.job) ?? lane;
    const event_type: LaneEventType = status === "blocked" || status === "completed" || status === "error" ? status
      : status === "running" && ts(e.started_at) === at ? "started" : "progress";
    return [{ id: e.id != null ? String(e.id) : `${machine}:${lane}:${at}`, lane_id: lane, lane_name: name, event_type,
      message: [state || "update", pct != null ? `${Math.round(pct)}%` : null, waiting ? `waiting on ${waiting}` : null].filter(Boolean).join(" · "),
      timestamp: at, machine }];
  }).sort((a, b) => b.timestamp.localeCompare(a.timestamp));
}

const EVENT_FOR: Record<LaneStatus, LaneEventType> = {
  running: "progress", idle: "progress", paused: "progress", blocked: "blocked", error: "error", completed: "completed",
};
/** Feed derived from current lanes, used when the lane feed itself is unavailable. */
export const eventsFromLanes = (lanes: FleetLane[]): FleetLaneEvent[] => lanes.map((l) => ({
  id: `${l.id}:${l.updated_at}`, lane_id: l.id, lane_name: l.name, event_type: EVENT_FOR[l.status], message: l.task, timestamp: l.updated_at, machine: l.machine,
}));
export const eventsFromControlLog = (rows: ControlLogRow[], lanes: FleetLane[] = []): FleetLaneEvent[] => {
  const by = new Map(lanes.map((l) => [l.id, l]));
  return rows.map((r) => ({ id: `control-${r.id}`, lane_id: r.lane_id, lane_name: by.get(r.lane_id)?.name ?? r.lane_id, event_type: "control",
    message: `${r.action} ${r.status}${r.reason ? ` · ${r.reason}` : ""}`, timestamp: isoOf(r.recorded_at) ?? "", machine: by.get(r.lane_id)?.machine ?? "" }));
};
export const mergeLaneFeed = (lists: FleetLaneEvent[][], limit = 100) =>
  [...new Map(lists.flat().map((e) => [e.id, e])).values()].sort((a, b) => b.timestamp.localeCompare(a.timestamp)).slice(0, limit);

// ---------------------------------------------------------------- topology
/** Thunderbolt 5's nominal symmetric rate. Not a measurement. */
export const TB5_NOMINAL_GBPS = 80;
const POS: Record<string, [number, number]> = { studio: [50, 30], proled: [20, 65], rogster: [80, 65], relay: [50, 88], box: [50, 8] };

export function buildTopology(beats: FleetBeat[], relay: { status: RelayStatus; url: string; machines?: RelayMachine[] }, now: Date): FleetTopology {
  const by = new Map(beats.map((b) => [machineKey(b.machine_id), b]));
  const remote = new Map((relay.machines ?? []).map((m) => [machineKey(m.id), m]));
  const up = (id: string) => isBeatFresh(by.get(id), now) || remote.get(id)?.online === true;
  // A fresh heartbeat is newer than the relay's snapshot, so it decides gaming mode.
  const gaming = (id: string) => up(id) && (isBeatFresh(by.get(id), now) ? by.get(id)?.gaming_mode === true : remote.get(id)?.gaming === true);
  const chain = ["studio", "rogster", "proled"], eligible = chain.filter((id) => isBeatFresh(by.get(id), now) && !gaming(id));
  const leader = eligible.find((id) => by.get(id)?.is_leader) ?? eligible[0] ?? null;
  const ids = [...chain, ...[...remote.keys()].filter((id) => !chain.includes(id) && id !== "relay")];
  const nodes = ids.map((id, i): TopologyNode => {
    const b = by.get(id), online = up(id), game = gaming(id), optional = isOptionalStandbyMachine(id), meta = isObj(b?.meta) ? b.meta : {};
    const role: TopologyNode["role"] = id === leader ? "leader" : game ? "gaming" : optional ? "optional_standby" : online ? "standby" : "down";
    const badges = [id === leader ? "Leader" : null, optional ? "Optional standby" : null, id === "rogster" && online ? (game ? "Gaming" : "AI") : null,
      remote.get(id)?.paused ? "Paused" : null].filter((x): x is string => !!x);
    const pct = (v: unknown) => (isBeatFresh(b, now) ? num(v) : null);
    const [x, y] = POS[id] ?? [10 + ((i * 20) % 80), 8];
    return { id, label: machineLabel(id), role, status: game ? "gaming" : online ? "online" : optional ? "standby" : "offline",
      ip_or_host: str(meta.host) ?? str(meta.hostname) ?? id, badges, cpu_pct: pct(b?.cpu_pct), ram_pct: pct(b?.ram_pct), gpu_pct: pct(b?.gpu_pct), x, y };
  });
  let host = relay.url;
  try { host = new URL(relay.url).host; } catch { /* keep raw */ }
  nodes.push({ id: "relay", label: machineLabel("relay"), role: "relay", status: relay.status === "connected" ? "online" : relay.status === "unconfigured" ? "standby" : "offline",
    ip_or_host: host, badges: relay.status === "unconfigured" ? ["Not configured"] : [], cpu_pct: null, ram_pct: null, gpu_pct: null, x: POS.relay[0], y: POS.relay[1] });

  const pair = (a: string, b: string): TopologyLink["status"] =>
    up(a) && up(b) ? "active" : (up(a) || isOptionalStandbyMachine(a)) && (up(b) || isOptionalStandbyMachine(b)) ? "standby" : "down";
  const https: TopologyLink["status"] = relay.status === "connected" ? "active" : relay.status === "unconfigured" ? "standby" : "down";
  const links: TopologyLink[] = [
    { id: "studio-proled-tb5", from: "studio", to: "proled", label: "TB5 RDMA", kind: "tb5_rdma", status: pair("studio", "proled"), bandwidth_gbps: TB5_NOMINAL_GBPS, latency_ms: null },
    { id: "studio-rogster-tailscale", from: "studio", to: "rogster", label: "Tailscale", kind: "tailscale", status: pair("studio", "rogster"), bandwidth_gbps: null, latency_ms: null },
    { id: "studio-relay-https", from: "studio", to: "relay", label: "HTTPS relay", kind: "https_relay", status: https === "active" && !up("studio") ? "degraded" : https, bandwidth_gbps: null, latency_ms: null },
  ];
  for (const n of nodes) if (!chain.includes(n.id) && n.id !== "relay")
    links.push({ id: `${n.id}-relay-https`, from: n.id, to: "relay", label: "HTTPS relay", kind: "https_relay", status: n.status === "offline" ? "down" : https, bandwidth_gbps: null, latency_ms: null });
  return { nodes, links };
}

// ---------------------------------------------------------------- services & routines
/**
 * No uptime history is stored for heartbeats, relay or feed, so their `uptime_pct` is the current reading (100 up, 0 down).
 * The AI usage routine is real history: the share of the last 7 days with at least one sync.
 */
export function buildServices(input: {
  beats: FleetBeat[]; accounts: AiFleetAccount[]; usage: FleetUsageRow[]; relayStatus: RelayStatus; relayAt: string | null;
  laneFeedStatus: RelayStatus; laneFeedAt: string | null; relayServices?: RelayService[];
}, now: Date): FleetService[] {
  const out = input.beats.map((b): FleetService => {
    const fresh = isBeatFresh(b, now), optional = isOptionalStandbyMachine(b.machine_id), id = machineKey(b.machine_id);
    return { id: `watcher-${id}`, name: `${machineLabel(id)} watcher`, kind: "service", machine: id, status: fresh ? (b.gaming_mode ? "standby" : "healthy") : optional ? "standby" : "down",
      uptime_pct: fresh ? 100 : 0, last_run_at: isoOf(b.last_seen), next_run_at: null,
      detail: fresh ? (b.gaming_mode ? "Yielding while gaming" : b.is_leader ? "Leader heartbeat live" : "Heartbeat live") : optional ? "Optional standby · asleep" : "Heartbeat stale" };
  });
  const link = (id: string, name: string, s: RelayStatus, at: string | null): FleetService => ({ id, name, kind: "service", machine: "cloud",
    status: s === "connected" ? "healthy" : s === "unconfigured" ? "standby" : "down", uptime_pct: s === "connected" ? 100 : 0, last_run_at: at, next_run_at: null,
    detail: s === "connected" ? "Connected" : s === "unconfigured" ? "Read token not configured" : "Unreachable" });
  out.push(link("fleet-relay", "Fleet relay", input.relayStatus, input.relayAt), link("lane-feed", "Lane feed", input.laneFeedStatus, input.laneFeedAt));

  const last = input.accounts.map((a) => a.last_synced_at).sort().at(-1) ?? null;
  const ageMin = last ? (now.getTime() - Date.parse(last)) / 60000 : Infinity;
  const oldest = Date.parse(`${todayEt(now)}T00:00:00Z`) - 6 * DAY;
  const days = new Set(input.usage.filter((u) => (num(u.samples) ?? 1) > 0).map((u) => isoOf(u.usage_date)?.slice(0, 10))
    .filter((d): d is string => !!d && Date.parse(`${d}T00:00:00Z`) >= oldest));
  out.push({ id: "ai-usage-sync", name: "AI usage sync", kind: "routine", machine: input.accounts.find((a) => a.collector_machine)?.collector_machine ?? "studio",
    status: ageMin <= 90 ? "healthy" : ageMin <= 1440 ? "degraded" : "down", uptime_pct: r1((Math.min(7, days.size) / 7) * 100), last_run_at: last, next_run_at: null,
    detail: last ? `${input.accounts.length} accounts · synced ${days.size} of last 7 days` : "Never synced" });
  for (const s of input.relayServices ?? []) {
    const status = s.state === "not_connected" ? "standby" : s.state !== "ok" ? "down" : s.stale || (s.percent ?? 0) >= 80 ? "degraded" : "healthy";
    out.push({ id: `quota-${s.id}`, name: s.label, kind: "service", machine: "cloud", status, uptime_pct: s.state === "ok" ? 100 : 0, last_run_at: s.as_of, next_run_at: null,
      detail: s.note ?? (s.percent != null ? `${Math.round(s.percent)}% of allowance used` : s.state.replace(/_/g, " ")) });
  }
  return out;
}

// ---------------------------------------------------------------- models
/** Local models from relay machines and heartbeat metadata, plus each cloud account's models. */
export function buildModels(accounts: AiFleetAccount[], beats: FleetBeat[], relayMachines: RelayMachine[], now: Date): FleetModel[] {
  const out = new Map<string, FleetModel>();
  const put = (m: FleetModel) => { if (!out.has(m.id)) out.set(m.id, m); };
  const local = (host: string, raw: Record<string, unknown>, status: FleetModel["status"]) => {
    const name = str(raw.name) ?? str(raw.model);
    if (name) put({ id: `${host}:${name}`, name, provider: str(raw.provider) ?? "local", location: "local", host_or_account: machineLabel(host), status,
      vram_gb: num(raw.vram_gb), context_k: num(raw.context_k), quantization: str(raw.quantization) ?? name.match(/(?:^|[-_:])(q\d\w*|\d+-?bit|fp16|bf16)/i)?.[1] ?? null, speed_tps: num(raw.speed_tps) });
  };
  for (const b of beats) {
    const list = isObj(b.meta) && Array.isArray(b.meta.models) ? b.meta.models : [], fresh = isBeatFresh(b, now);
    for (const m of list) local(machineKey(b.machine_id), isObj(m) ? m : { name: m }, fresh && isObj(m) && (m.loaded === true || m.status === "loaded") ? "loaded" : "unloaded");
  }
  for (const m of relayMachines) {
    for (const name of m.loaded) local(machineKey(m.id), { name }, m.online ? "loaded" : "unloaded");
    for (const name of m.available) local(machineKey(m.id), { name }, "unloaded");
  }
  for (const a of accounts) {
    const usable = !["needs_reauth", "unknown"].includes(computeEffectiveStatus(a, now));
    const limited = (a.remaining_pct != null && a.remaining_pct <= 0) || (a.billing_mode !== "flat" && a.balance_usd != null && a.balance_usd <= 0);
    for (const name of a.models) put({ id: `${a.account_id}:${name}`, name, provider: a.provider, location: "cloud", host_or_account: a.display_name,
      status: limited ? "rate_limited" : usable ? "available" : "unloaded", vram_gb: null, context_k: null, quantization: null, speed_tps: null });
  }
  return [...out.values()];
}

// ---------------------------------------------------------------- alerts
export const SNOOZE_1H_MS = HOUR;
/** An acknowledgement expires after a day, so a problem that persists or comes back under the same key resurfaces. */
export const ACK_TTL_MS = DAY;
export const snoozeUntil = (now: Date) => new Date(now.getTime() + SNOOZE_1H_MS).toISOString();
export const ALERT_ACTIONS: readonly AlertAction[] = ["acknowledge", "snooze_1h", "unsnooze"];

export function applyAlertAction(action: AlertAction, now: Date): { state: AlertState; snoozed_until: string | null } {
  if (action === "acknowledge") return { state: "acknowledged", snoozed_until: null };
  return action === "snooze_1h" ? { state: "snoozed", snoozed_until: snoozeUntil(now) } : { state: "active", snoozed_until: null };
}
export function validateAlertAction(b: Record<string, unknown>): Result<{ key: string; action: AlertAction }> {
  const key = str(b.key);
  if (!key || key.length > 200) return { ok: false, error: "key is required (max 200 characters)" };
  if (!ALERT_ACTIONS.includes(b.action as AlertAction)) return { ok: false, error: "action must be acknowledge|snooze_1h|unsnooze" };
  return { ok: true, value: { key, action: b.action as AlertAction } };
}

export function mergeAlertStates(alerts: RelayAlert[], rows: AlertStateRow[], now: Date): FleetAlert[] {
  const by = new Map(rows.map((r) => [r.alert_key, r])), t = now.getTime();
  const sev = { critical: 0, warning: 1, info: 2 }, st = { active: 0, snoozed: 1, acknowledged: 2 };
  return [...new Map(alerts.map((a) => [a.key, a])).values()].map((a): FleetAlert => {
    const r = by.get(a.key), until = isoOf(r?.snoozed_until), acked = isoOf(r?.updated_at);
    if (r?.state === "snoozed" && until && Date.parse(until) > t) return { ...a, state: "snoozed", snoozed_until: until };
    if (r?.state === "acknowledged" && acked && t - Date.parse(acked) < ACK_TTL_MS) return { ...a, state: "acknowledged", snoozed_until: null };
    return { ...a, state: "active", snoozed_until: null };
  }).sort((a, b) => st[a.state] - st[b.state] || sev[a.severity] - sev[b.severity] || b.created_at.localeCompare(a.created_at) || a.key.localeCompare(b.key));
}

export function buildAlerts(input: {
  beats: FleetBeat[]; accounts: AiFleetAccount[]; pacers: FleetPacer[]; lanes: FleetLane[]; relayStatus: RelayStatus;
  relayAlerts?: RelayAlert[]; prefs: FleetManagerSettings["alert_prefs"];
}, now: Date): RelayAlert[] {
  const { beats, accounts, pacers, lanes, relayStatus, prefs } = input, out: RelayAlert[] = [], at = now.toISOString();
  const seen = new Map(beats.map((b) => [b.machine_id, isoOf(b.last_seen) ?? at]));
  // Skips optional standby machines by design.
  for (const m of computeStaleMachineAlerts(beats, now))
    out.push({ key: m.key, severity: "critical", source: machineKey(m.machine_id), title: m.title, message: m.body, created_at: seen.get(m.machine_id) ?? at });
  if (!prefs.mute_optional_standby) for (const b of beats) if (isOptionalStandbyMachine(b.machine_id) && !isBeatFresh(b, now))
    out.push({ key: `machine:${machineKey(b.machine_id)}:standby`, severity: "info", source: machineKey(b.machine_id), title: `${machineLabel(b.machine_id)} is asleep`,
      message: "Optional standby machine is offline.", created_at: seen.get(b.machine_id) ?? at });
  for (const a of accounts) {
    const base = { source: a.account_id, created_at: a.last_synced_at };
    if (a.status === "needs_reauth") out.push({ ...base, key: `${a.account_id}:needs_reauth`, severity: "critical", title: `${a.display_name} needs re-auth`, message: "Sign in again from AI Fleet." });
    if (a.billing_mode !== "flat" || a.provider.toLowerCase() === "deepseek") if (a.balance_usd != null && a.balance_usd < prefs.low_credit_threshold_usd)
      out.push({ ...base, key: `${a.account_id}:low_balance`, severity: a.balance_usd <= 0 ? "critical" : "warning", title: `${a.display_name} balance low`,
        message: `$${a.balance_usd.toFixed(2)} left (below $${prefs.low_credit_threshold_usd.toFixed(2)}).` });
  }
  const synced = new Map(accounts.map((a) => [a.account_id, a.last_synced_at]));
  for (const p of pacers) if (p.status === "hot" || p.status === "critical")
    out.push({ key: `${p.account_id}:pace`, severity: p.status === "critical" ? "critical" : "warning", source: p.account_id, title: `${p.display_name} running ${p.used_pct >= 95 ? "out" : "hot"}`,
      message: `${p.used_pct}% used, ${p.expected_pct}% expected${p.hours_until_reset != null ? `, resets in ${p.hours_until_reset}h` : ""}.`, created_at: synced.get(p.account_id) ?? at });
  // Watcher lanes are already covered by the machine alerts above.
  for (const l of lanes) if (l.engine !== "watcher" && (l.status === "blocked" || l.status === "error"))
    out.push({ key: `lane:${l.id}:${l.status}`, severity: l.status === "error" ? "critical" : "warning", source: l.machine, title: `${l.name} ${l.status === "error" ? "failed" : "blocked"}`, message: l.task, created_at: l.updated_at });
  if (relayStatus === "unreachable") out.push({ key: "relay:unreachable", severity: "warning", source: "relay", title: "Fleet relay unreachable", message: "Showing Alena's own telemetry.", created_at: at });
  return [...out, ...(input.relayAlerts ?? []).filter((a) => !(prefs.mute_optional_standby && isOptionalStandbyMachine(a.source)))];
}

// ---------------------------------------------------------------- lane control
export const LANE_ACTIONS: readonly LaneAction[] = ["pause", "resume", "restart"];
export function validateControl(b: Record<string, unknown>): Result<{ lane_id: string; action: LaneAction; reason: string | null }> {
  const lane_id = str(b.lane_id);
  if (!lane_id || !/^[\w.:@/-]{1,128}$/.test(lane_id)) return { ok: false, error: "lane_id is required (letters, digits and . _ : @ / - only)" };
  if (!LANE_ACTIONS.includes(b.action as LaneAction)) return { ok: false, error: "action must be pause|resume|restart" };
  if (b.reason != null && typeof b.reason !== "string") return { ok: false, error: "reason must be a string" };
  return { ok: true, value: { lane_id, action: b.action as LaneAction, reason: str(b.reason)?.slice(0, 500) ?? null } };
}

// ---------------------------------------------------------------- settings
export const DEFAULT_RELAY_URL = "https://live-minimap-ak.fly.dev";
export const DEFAULT_LANE_FEED_URL = "https://pocket-fleet-suggest.vercel.app/api/lanes";
/** Lane controls start off: they act on real machines, so enabling them is an explicit choice. */
export const DEFAULT_FLEET_SETTINGS: FleetManagerSettings = {
  relay_url: DEFAULT_RELAY_URL, relay_token_set: false, controls_enabled: false, lane_feed_url: DEFAULT_LANE_FEED_URL, lane_feed_poll_sec: 20,
  account_tap_action: "details", desk_night_dimming: true, desk_dim_start_hour: 22, desk_dim_end_hour: 7, desk_burn_in_shift: true,
  alert_prefs: { mute_optional_standby: true, low_credit_threshold_usd: 5, high_pace_threshold_pct: 15, snooze_default_minutes: 60 },
};

type Rule = (v: unknown) => boolean;
const bool: Rule = (v) => typeof v === "boolean";
const range = (lo: number, hi: number, int = false): Rule => (v) => typeof v === "number" && v >= lo && v <= hi && (!int || Number.isInteger(v));
/** Server tokens are sent to these URLs, so only https on an allowed host is accepted. */
export function isAllowedFleetUrl(v: unknown, hosts: readonly string[]): v is string {
  if (typeof v !== "string") return false;
  try {
    const u = new URL(v);
    return u.protocol === "https:" && !u.username && !u.password && hosts.includes(u.host);
  } catch { return false; }
}

/** Merges a partial update over `base`. Read-only and unknown fields are ignored; any invalid field rejects the whole update. */
export function mergeFleetSettings(base: FleetManagerSettings, patch: Record<string, unknown>, allowedHosts: readonly string[]): Result<FleetManagerSettings> {
  const url: Rule = (v) => isAllowedFleetUrl(v, allowedHosts);
  const top: Record<string, Rule> = {
    relay_url: url, lane_feed_url: url, controls_enabled: bool, lane_feed_poll_sec: range(5, 3600, true),
    account_tap_action: (v) => v === "details" || v === "usage_url" || v === "prefer_app", desk_night_dimming: bool,
    desk_dim_start_hour: range(0, 23, true), desk_dim_end_hour: range(0, 23, true), desk_burn_in_shift: bool,
  };
  const prefs: Record<string, Rule> = {
    mute_optional_standby: bool, low_credit_threshold_usd: range(0, 10000), high_pace_threshold_pct: range(1, 100), snooze_default_minutes: range(1, 1440, true),
  };
  const next: Record<string, unknown> = { ...base }, nextPrefs: Record<string, unknown> = { ...base.alert_prefs };
  for (const [k, ok] of Object.entries(top)) if (patch[k] !== undefined) {
    if (!ok(patch[k])) return { ok: false, error: `invalid ${k}` };
    next[k] = patch[k];
  }
  if (patch.alert_prefs !== undefined) {
    if (!isObj(patch.alert_prefs)) return { ok: false, error: "invalid alert_prefs" };
    for (const [k, ok] of Object.entries(prefs)) if (patch.alert_prefs[k] !== undefined) {
      if (!ok(patch.alert_prefs[k])) return { ok: false, error: `invalid alert_prefs.${k}` };
      nextPrefs[k] = patch.alert_prefs[k];
    }
  }
  return { ok: true, value: { ...next, alert_prefs: nextPrefs } as FleetManagerSettings };
}

// ---------------------------------------------------------------- desk mode
/** Start is inclusive, end exclusive; wraps midnight. Equal hours mean never. */
export function isDeskNight(hour: number, startHour: number, endHour: number): boolean {
  if (startHour === endHour) return false;
  return startHour < endHour ? hour >= startHour && hour < endHour : hour >= startHour || hour < endHour;
}
export const etHour = (now: Date) => Number(new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "2-digit", hourCycle: "h23" }).format(now));
/** Display brightness multiplier: 0.35 at night, otherwise 1. `hour` defaults to New York time. */
export const deskBrightness = (s: Pick<FleetManagerSettings, "desk_night_dimming" | "desk_dim_start_hour" | "desk_dim_end_hour">, now: Date, hour = etHour(now)) =>
  s.desk_night_dimming && isDeskNight(hour, s.desk_dim_start_hour, s.desk_dim_end_hour) ? 0.35 : 1;

const SHIFTS: [number, number][] = [[0, 0], [1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1]];
/** Deterministic pixel offset that steps through 9 positions, one per minute. */
export function burnInShift(now: Date, enabled = true, px = 3): { x: number; y: number } {
  if (!enabled) return { x: 0, y: 0 };
  const [x, y] = SHIFTS[Math.floor(now.getTime() / 60000) % SHIFTS.length];
  return { x: x * px || 0, y: y * px || 0 };
}

// ---------------------------------------------------------------- review packets
/** Two images must fit in one request under Vercel's 4.5 MB body limit. */
export const MAX_REVIEW_IMAGE_CHARS = 1_500_000;
export const MAX_REVIEW_ANNOTATION_CHARS = 64_000;
export const REVIEW_ID_RE = /^[\w-]{1,64}$/;
/** Undefined fields were not sent: updates keep the stored value, new reviews use the default. */
export type ReviewInput = {
  id?: string; title: string; notes: string; status?: ReviewStatus; image_a?: string | null; image_b?: string | null; annotations?: unknown[];
};
export function validateReview(b: Record<string, unknown>): Result<ReviewInput> {
  const fail = (error: string) => ({ ok: false as const, error });
  const title = str(b.title);
  if (!title || title.length > 200) return fail("title is required (max 200 characters)");
  if (typeof b.notes !== "string" || b.notes.length > 20_000) return fail("notes must be a string (max 20000 characters)");
  const value: ReviewInput = { title, notes: b.notes };
  if (b.id !== undefined) {
    if (typeof b.id !== "string" || !REVIEW_ID_RE.test(b.id)) return fail("invalid id");
    value.id = b.id;
  }
  if (b.status !== undefined) {
    if (b.status !== "open" && b.status !== "approved" && b.status !== "needs_fix") return fail("status must be open|approved|needs_fix");
    value.status = b.status;
  }
  for (const k of ["image_a", "image_b"] as const) {
    const v = b[k];
    if (v === undefined) continue;
    if (v !== null) {
      if (typeof v !== "string" || !/^(data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/]+=*$|https:\/\/[^\s"'<>]+$)/.test(v)) return fail(`${k} must be a PNG, JPEG or WebP data URL, an https URL, or null`);
      if (v.length > MAX_REVIEW_IMAGE_CHARS) return fail(`${k} is too large`);
    }
    value[k] = v;
  }
  if (b.annotations !== undefined) {
    if (!Array.isArray(b.annotations) || b.annotations.length > 200) return fail("annotations must be an array (max 200)");
    if (JSON.stringify(b.annotations).length > MAX_REVIEW_ANNOTATION_CHARS) return fail("annotations are too large");
    value.annotations = b.annotations;
  }
  return { ok: true, value };
}

// ---------------------------------------------------------------- status assembly
export type FleetTelemetry = {
  settings: FleetManagerSettings; beats: FleetBeat[]; accounts: AiFleetAccount[]; usage: FleetUsageRow[]; alertStates: AlertStateRow[]; controlLog: ControlLogRow[];
  relay: { status: RelayStatus; snapshot: RelaySnapshot | null }; laneFeed: { status: RelayStatus; events: FleetLaneEvent[] | null };
};
export type LaneFeedSource = "lane_feed" | "relay" | "alena_telemetry";
export const resolveLanes = (t: Pick<FleetTelemetry, "relay" | "beats">, now: Date) => sortLanes(t.relay.snapshot?.lanes ?? buildWatcherLanes(t.beats, now));
export function resolveLaneFeed(t: Pick<FleetTelemetry, "relay" | "laneFeed" | "controlLog">, lanes: FleetLane[]): { events: FleetLaneEvent[]; source: LaneFeedSource } {
  const source: LaneFeedSource = t.laneFeed.events ? "lane_feed" : t.relay.snapshot ? "relay" : "alena_telemetry";
  return { events: mergeLaneFeed([t.laneFeed.events ?? eventsFromLanes(lanes), eventsFromControlLog(t.controlLog, lanes)]), source };
}

export function buildFleetStatus(t: FleetTelemetry, now: Date): FleetManagerStatusResponse {
  const { settings, beats } = t, snap = t.relay.snapshot, prefs = settings.alert_prefs;
  const accounts = t.accounts.length ? t.accounts : snap?.accounts ?? [];
  const lanes = resolveLanes(t, now), feed = resolveLaneFeed(t, lanes).events;
  const daily = buildBurnDaily(t.usage, now), pacers = buildPacers(accounts, now, prefs.high_pace_threshold_pct);
  const services = buildServices({ beats, accounts, usage: t.usage, relayStatus: t.relay.status, relayAt: snap?.generated_at ?? null,
    laneFeedStatus: t.laneFeed.status, laneFeedAt: t.laneFeed.events?.[0]?.timestamp ?? null, relayServices: snap?.services }, now);
  const alerts = mergeAlertStates(buildAlerts({ beats, accounts, pacers, lanes, relayStatus: t.relay.status, relayAlerts: snap?.alerts, prefs }, now), t.alertStates, now);
  return {
    generated_at: now.toISOString(), relay_configured: t.relay.status !== "unconfigured", relay_url: settings.relay_url, relay_status: t.relay.status,
    overview: {
      active_lanes: lanes.filter((l) => l.status === "running").length, blocked_lanes: lanes.filter((l) => l.status === "blocked").length, total_lanes: lanes.length,
      healthy_services: services.filter((s) => s.status === "healthy").length, total_services: services.length,
      active_alerts: alerts.filter((a) => a.state === "active").length, best_lane: computeBestAvailableLane(accounts, now)?.display_name ?? null, sparkline_7d: toSparkline(daily),
    },
    burn: { period_days: 7, daily, pacers }, lanes, lane_feed: feed, services,
    topology: buildTopology(beats, { status: t.relay.status, url: settings.relay_url, machines: snap?.machines }, now),
    models: buildModels(accounts, beats, snap?.machines ?? [], now), alerts, settings,
  };
}
