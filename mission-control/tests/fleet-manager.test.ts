import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const calls: { text: string; values: unknown[] }[] = [];
let router: (text: string) => unknown[] = () => [];
vi.mock("@/lib/db", () => ({
  sql: () => (strings: TemplateStringsArray, ...values: unknown[]) => {
    const text = strings.join("?");
    calls.push({ text, values });
    try { return Promise.resolve(router(text)); } catch (e) { return Promise.reject(e); }
  },
}));

import type { AiFleetAccount } from "@/lib/aiFleet";
import {
  ACK_TTL_MS, DEFAULT_FLEET_SETTINGS, MAX_REVIEW_IMAGE_CHARS, applyAlertAction, buildAlerts, buildBurnDaily, buildFleetStatus, buildLaneGraph, buildModels, buildPacers,
  buildServices, buildTopology, buildWatcherLanes, burnInShift, computePacer, deskBrightness, etHour, filterLanes, formatLaneClock, groupLanes, isDeskNight,
  mergeAlertStates, mergeFleetSettings, normalizeLaneStatus, parseLaneFeed, parseRelaySnapshot, toSparkline, validateAlertAction, validateControl, validateReview, windowHours,
  type FleetBeat, type FleetLane, type FleetTelemetry, type RelayAlert,
} from "@/lib/fleetManager";
import { allowedFleetHosts, relayEndpoint } from "@/lib/fleetStore";
import { FLEET_MANAGER_DDL } from "@/lib/migrate";
import * as statusRoute from "@/app/api/fleet/status/route";
import * as lanesRoute from "@/app/api/fleet/lanes/route";
import * as feedRoute from "@/app/api/fleet/lane-feed/route";
import * as controlRoute from "@/app/api/fleet/control/route";
import * as alertsRoute from "@/app/api/fleet/alerts/route";
import * as settingsRoute from "@/app/api/fleet/settings/route";
import * as reviewsRoute from "@/app/api/fleet/reviews/route";

const NOW = new Date("2026-12-29T15:00:00Z"); // 10:00 ET
const at = (min: number) => new Date(NOW.getTime() + min * 60000).toISOString();
const HOSTS = ["live-minimap-ak.fly.dev", "pocket-fleet-suggest.vercel.app"];
const S = DEFAULT_FLEET_SETTINGS;
const acct = (o: Partial<AiFleetAccount> & { account_id: string }): AiFleetAccount => ({
  display_name: o.account_id, provider: "x", models: [], billing_mode: "flat", monthly_cost_usd: 0, status: "ok", remaining_pct: 50, balance_usd: null,
  credits_remaining: null, primary_window: "weekly", windows: [], resets_at: at(3.5 * 1440), source: "collector", collector_machine: "studio", detail: null,
  is_primary: true, last_synced_at: at(-5), ...o,
});
const lane = (o: Partial<FleetLane> & { id: string }): FleetLane => ({
  name: o.id, engine: "claude", model: "opus", repo: "alena", branch: "main", machine: "studio", status: "running", task: "work", started_at: at(-60), updated_at: at(-1),
  elapsed_sec: 3600, progress_pct: 0, parent_id: null, depends_on: [], tokens_used: 0, cost_usd: 0, can_control: false, ...o,
});
const beat = (machine_id: string, min = -1, o: Partial<FleetBeat> = {}): FleetBeat => ({ machine_id, last_seen: at(min), gaming_mode: false, is_leader: machine_id === "studio", ...o });
const BEATS = [beat("studio"), beat("rogster"), beat("proled", -600)];
const relay = (status: "connected" | "unconfigured" | "unreachable" = "connected") => ({ status, url: S.relay_url });
const SNAPSHOT = {
  schemaVersion: 1, generatedAt: at(-1),
  machines: [{ id: "box", name: "box", kind: "box", online: true, lastSeen: at(-1), models: { loaded: [], available: [] }, gamingMode: false },
    { id: "proled", name: "proled", kind: "mac", online: true, lastSeen: at(-1), models: { loaded: ["qwen3.8:27b-4bit"], available: ["mimo:9b"] }, gamingMode: false }],
  lanes: [{ id: "a", project: "alena", engine: "claude", model: "opus", job: "fm-lane1", status: "running", startedAt: at(-10), elapsedSec: 540, host: "box", branch: null, note: null, costUSD: null },
    { id: "b", project: "alena", engine: "codex", model: "gpt", job: "fm-lane2", status: "blocked", startedAt: null, elapsedSec: 0, host: "box", branch: "x", note: "needs input", costUSD: 1.5 }],
  accounts: [{ id: "claude", provider: "claude", label: "Claude", asOf: at(-3), fiveHour: { usedPercent: 101, resetsAt: at(60) }, weekly: { usedPercent: 46, resetsAt: at(2880) }, stale: false }],
  services: [{ id: "xcode-cloud", label: "Xcode Cloud", unit: "hours", state: "ok", limit: 25, used: 21, percent: 84, asOf: at(-5), stale: false }],
  alerts: [{ id: "x", severity: "warning", since: at(-9), source: "claude", message: "Usage", code: "usage_threshold" }],
};

describe("schema", () => {
  it("only creates the four new tables", () => {
    expect(FLEET_MANAGER_DDL).toHaveLength(4);
    for (const t of ["fleet_alert_states", "fleet_settings", "fleet_review_items", "fleet_lane_control_log"])
      expect(FLEET_MANAGER_DDL.some((s) => s.startsWith(`CREATE TABLE IF NOT EXISTS ${t} (`))).toBe(true);
    expect(FLEET_MANAGER_DDL.join(" ")).not.toMatch(/\b(DROP|ALTER|DELETE|TRUNCATE)\b/i);
  });
});

describe("burn chart", () => {
  it("zero-fills 7 New York days and keeps account costs summing to the total", () => {
    const d = buildBurnDaily([
      { account_id: "a", usage_date: "2026-12-29", spend_usd: 1.25, credits_used: 10 }, { account_id: "b", usage_date: "2026-12-29", spend_usd: "0.75", credits_used: 5 },
      { account_id: "a", usage_date: new Date("2026-12-23T00:00:00Z"), spend_usd: 2 }, { account_id: "a", usage_date: "2026-12-22", spend_usd: 99 },
    ], NOW);
    expect(d.map((x) => x.date)).toEqual(["2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27", "2026-12-28", "2026-12-29"]);
    expect(d[6]).toEqual({ date: "2026-12-29", cost_usd: 2, units: 15, by_account: { a: 1.25, b: 0.75 } });
    expect(d[0].cost_usd).toBe(2);
    expect(toSparkline(d)[6]).toEqual({ date: "2026-12-29", total_cost_usd: 2, total_units: 15 });
  });
  it("uses the New York date just after midnight UTC", () => {
    expect(buildBurnDaily([], new Date("2026-12-29T02:00:00Z")).at(-1)!.date).toBe("2026-12-28");
  });
});

describe("usage pacer", () => {
  const mid = at(3.5 * 1440);
  it.each([[50, "on_track", 100], [30, "under", 60], [70, "hot", 140], [85, "critical", 170], [96, "critical", 192]] as const)("%i%% used at mid-week is %s", (used, status, projected) => {
    expect(computePacer({ used_pct: used, reset_at: mid }, NOW)).toMatchObject({ expected_pct: 50, delta_pct: used - 50, status, hours_until_reset: 84, projected_end_pct: projected });
  });
  it("does not invent a pace for an unknown or past reset", () => {
    expect(computePacer({ used_pct: 80, reset_at: null }, NOW)).toMatchObject({ delta_pct: 0, status: "on_track", hours_until_reset: null, projected_end_pct: 80 });
    expect(computePacer({ used_pct: 80, reset_at: at(-5) }, NOW)).toMatchObject({ delta_pct: 0, hours_until_reset: 0 });
  });
  it("stays finite right after a reset", () => {
    expect(computePacer({ used_pct: 1, reset_at: at(10080) }, NOW)).toMatchObject({ expected_pct: 0, status: "on_track", projected_end_pct: 50 });
  });
  it("reads window labels", () => {
    expect(["5h", "five_hour", "weekly", "7d", "7_day", "daily", "monthly", null].map(windowHours)).toEqual([5, 5, 168, 168, 168, 24, 720, 168]);
  });
  it("prefers the weekly window in either label format, skips accounts without a quota, sorts hottest first", () => {
    const p = buildPacers([
      acct({ account_id: "calm" }), acct({ account_id: "deepseek", remaining_pct: null }),
      acct({ account_id: "claude", remaining_pct: 99, primary_window: "5h", windows: [{ window: "weekly", remaining_pct: 25, resets_at: mid }] as never }),
    ], NOW);
    expect(p.map((x) => x.account_id)).toEqual(["claude", "calm"]);
    expect(p[0]).toMatchObject({ used_pct: 75, status: "hot", usage_url: "https://claude.ai/settings/usage" });
  });
});

describe("lanes", () => {
  const lanes = [lane({ id: "a" }), lane({ id: "b", machine: "rogster", status: "blocked", parent_id: "a" }), lane({ id: "c", engine: "codex", depends_on: ["b", "ghost", "c"], task: "iOS build" })];
  it("filters, groups and formats clocks", () => {
    expect(filterLanes(lanes, { status: "blocked" }).map((l) => l.id)).toEqual(["b"]);
    expect(filterLanes(lanes, { machine: "STUDIO", engine: "all", q: "ios" }).map((l) => l.id)).toEqual(["c"]);
    expect(groupLanes(lanes, "machine").map((g) => [g.key, g.lanes.length])).toEqual([["rogster", 1], ["studio", 2]]);
    expect([-1, 45, 725, 11049, 183600, NaN].map(formatLaneClock)).toEqual(["0s", "45s", "12:05", "3:04:09", "2d 3h", "0s"]);
  });
  it("builds a graph, dropping missing and self edges, and survives cycles", () => {
    const g = buildLaneGraph(lanes);
    expect(g.edges.map((e) => [e.id, e.kind])).toEqual([["a->b", "parent"], ["b->c", "dependency"]]);
    expect(g.nodes.map((n) => n.depth)).toEqual([0, 1, 2]);
    expect(buildLaneGraph([lane({ id: "x", depends_on: ["y"] }), lane({ id: "y", depends_on: ["x"] })]).nodes.every((n) => Number.isFinite(n.depth))).toBe(true);
  });
  it("maps wire statuses", () => {
    expect(["running", "queued", "waiting", "done", "failed", "paused", "??"].map(normalizeLaneStatus)).toEqual(["running", "idle", "blocked", "completed", "error", "paused", "idle"]);
  });
  it("derives fallback watcher lanes without marking a sleeping PROLED as an error", () => {
    const w = buildWatcherLanes([beat("studio", -1, { uptime_seconds: 120 }), beat("rogster", -30), beat("proled", -600)], NOW);
    expect(w.map((l) => l.status)).toEqual(["running", "error", "idle"]);
    expect(w[0]).toMatchObject({ elapsed_sec: 120, started_at: at(-3), can_control: false });
  });
});

describe("wire formats", () => {
  it("parses the relay v1 snapshot", () => {
    const s = parseRelaySnapshot(SNAPSHOT, NOW, true)!;
    expect(s.lanes[0]).toMatchObject({ id: "a", name: "fm-lane1", repo: "alena", machine: "box", elapsed_sec: 540, can_control: true });
    expect(s.lanes[1]).toMatchObject({ status: "blocked", cost_usd: 1.5, started_at: SNAPSHOT.generatedAt, task: "needs input" });
    expect(s.accounts[0]).toMatchObject({ account_id: "claude", remaining_pct: 54, primary_window: "weekly" });
    expect(parseRelaySnapshot(SNAPSHOT, NOW)!.lanes[0].can_control).toBe(false);
    for (const x of [null, [], { machines: [] }, "x"]) expect(parseRelaySnapshot(x, NOW)).toBeNull();
  });
  it("parses the lane feed, newest first", () => {
    const e = parseLaneFeed({ events: [
      { id: "1", lane_id: "l", machine: "m1", engine: "claude", job: "job", state: "running", started_at: at(-9), updated_at: at(-9) },
      { id: "2", lane_id: "l", machine: "m1", engine: "claude", job: "job", state: "waiting", pct: 40, waiting_on: "review", updated_at: at(-2) }, { lane_id: "bad" },
    ], next_since: "2" })!;
    expect(e.map((x) => [x.id, x.event_type])).toEqual([["2", "blocked"], ["1", "started"]]);
    expect(e[0].message).toBe("waiting · 40% · waiting on review");
    expect(parseLaneFeed({ lanes: [] })).toBeNull();
  });
});

describe("topology", () => {
  it("shows Studio leading, PROLED as optional standby and the TB5 link on standby", () => {
    const t = buildTopology(BEATS, relay(), NOW), n = Object.fromEntries(t.nodes.map((x) => [x.id, x]));
    expect(n.studio).toMatchObject({ role: "leader", status: "online" });
    expect(n.proled).toMatchObject({ role: "optional_standby", status: "standby", badges: ["Optional standby"] });
    expect(n.rogster).toMatchObject({ role: "standby", badges: ["AI"] });
    expect(n.relay).toMatchObject({ role: "relay", status: "online", ip_or_host: HOSTS[0] });
    expect(t.links.find((l) => l.kind === "tb5_rdma")).toMatchObject({ from: "studio", to: "proled", status: "standby", bandwidth_gbps: 80, latency_ms: null });
  });
  it("activates TB5 when both ends are up and drops it when Studio is down", () => {
    const tb5 = (b: FleetBeat[]) => buildTopology(b, relay(), NOW).links[0].status;
    expect(tb5([beat("studio"), beat("proled")])).toBe("active");
    expect(tb5([beat("studio", -30), beat("proled")])).toBe("down");
  });
  it("badges ROGSTER as Gaming and never lets it lead while gaming", () => {
    const r = buildTopology([beat("studio", -30), beat("rogster", -1, { gaming_mode: true, is_leader: true }), beat("proled")], relay(), NOW).nodes;
    expect(r.find((x) => x.id === "rogster")).toMatchObject({ role: "gaming", status: "gaming", badges: ["Gaming"] });
    expect(r.find((x) => x.id === "studio")).toMatchObject({ role: "down", status: "offline", cpu_pct: null });
    expect(r.find((x) => x.id === "proled")!.role).toBe("leader");
  });
});

describe("services and models", () => {
  it("reports watchers, links and the sync routine", () => {
    const s = buildServices({ beats: BEATS, accounts: [acct({ account_id: "a" })], usage: [{ account_id: "a", usage_date: "2026-12-29", samples: 3 }, { account_id: "a", usage_date: "2026-12-22" }],
      relayStatus: "unconfigured", relayAt: null, laneFeedStatus: "unreachable", laneFeedAt: null, relayServices: parseRelaySnapshot(SNAPSHOT, NOW)!.services }, NOW);
    const by = Object.fromEntries(s.map((x) => [x.id, x]));
    expect(by["watcher-studio"].status).toBe("healthy");
    expect(by["watcher-proled"].status).toBe("standby");
    expect(by["fleet-relay"].status).toBe("standby");
    expect(by["lane-feed"].status).toBe("down");
    expect(by["ai-usage-sync"]).toMatchObject({ kind: "routine", status: "healthy", uptime_pct: 14.3 });
    expect(by["quota-xcode-cloud"].status).toBe("degraded");
  });
  it("lists local and cloud models", () => {
    const m = buildModels([acct({ account_id: "claude", models: ["opus"] }), acct({ account_id: "codex", models: ["gpt"], remaining_pct: 0 })],
      [beat("rogster", -1, { meta: { models: [{ name: "ltx", loaded: true, vram_gb: 16 }] } })], parseRelaySnapshot(SNAPSHOT, NOW)!.machines, NOW);
    expect(m.map((x) => [x.id, x.location, x.status])).toEqual([["rogster:ltx", "local", "loaded"], ["proled:qwen3.8:27b-4bit", "local", "loaded"], ["proled:mimo:9b", "local", "unloaded"],
      ["claude:opus", "cloud", "available"], ["codex:gpt", "cloud", "rate_limited"]]);
    expect(m[0].vram_gb).toBe(16);
    expect(m[1].quantization).toBe("4bit");
  });
});

describe("alerts", () => {
  const base: RelayAlert = { key: "k", severity: "warning", source: "s", title: "t", message: "m", created_at: at(-10) };
  const row = (state: string, updated: string, until: string | null = null) => [{ alert_key: "k", state, snoozed_until: until, updated_at: updated }];
  it("acknowledges, snoozes for exactly one hour and unsnoozes", () => {
    expect(applyAlertAction("acknowledge", NOW)).toEqual({ state: "acknowledged", snoozed_until: null });
    expect(applyAlertAction("snooze_1h", NOW)).toEqual({ state: "snoozed", snoozed_until: at(60) });
    expect(applyAlertAction("unsnooze", NOW)).toEqual({ state: "active", snoozed_until: null });
  });
  it("reactivates expired snoozes and day-old acknowledgements", () => {
    const st = (r: ReturnType<typeof row>) => mergeAlertStates([base], r, NOW)[0].state;
    expect(st(row("snoozed", at(-1), at(59)))).toBe("snoozed");
    expect(st(row("snoozed", at(-61), at(0)))).toBe("active");
    expect(st(row("acknowledged", at(-1)))).toBe("acknowledged");
    expect(st(row("acknowledged", new Date(NOW.getTime() - ACK_TTL_MS).toISOString()))).toBe("active");
  });
  it("never flags a sleeping PROLED when muted, and only as info otherwise", () => {
    const input = { beats: [beat("rogster", -30), beat("proled", -600)], accounts: [], pacers: [], lanes: buildWatcherLanes(BEATS, NOW), relayStatus: "connected" as const,
      relayAlerts: [{ ...base, key: "relay:p", source: "proled", severity: "critical" as const }] };
    expect(buildAlerts({ ...input, prefs: S.alert_prefs }, NOW).map((a) => a.key)).toEqual(["machine:rogster:stale"]);
    const loud = buildAlerts({ ...input, relayAlerts: [], prefs: { ...S.alert_prefs, mute_optional_standby: false } }, NOW);
    expect(loud.find((a) => a.source === "proled")!.severity).toBe("info");
  });
  it("honors credit and pace thresholds", () => {
    const accounts = [acct({ account_id: "deepseek", provider: "deepseek", billing_mode: "payg", remaining_pct: null, balance_usd: 8 }), acct({ account_id: "hot", remaining_pct: 30 })];
    const keys = (low: number, pace: number) => buildAlerts({ beats: [], accounts, pacers: buildPacers(accounts, NOW, pace), lanes: [], relayStatus: "connected",
      prefs: { ...S.alert_prefs, low_credit_threshold_usd: low } }, NOW).map((a) => a.key);
    expect(keys(10, 15)).toEqual(["deepseek:low_balance", "hot:pace"]);
    expect(keys(5, 25)).toEqual([]);
  });
  it("validates actions", () => {
    expect(validateAlertAction({ key: "k", action: "snooze_1h" }).ok).toBe(true);
    for (const b of [{}, { key: "k", action: "delete" }, { key: "", action: "acknowledge" }]) expect(validateAlertAction(b).ok).toBe(false);
  });
});

describe("control, settings, desk and review validation", () => {
  it("validates controls", () => {
    expect(validateControl({ lane_id: "cw:job-1", action: "pause", reason: " x " })).toEqual({ ok: true, value: { lane_id: "cw:job-1", action: "pause", reason: "x" } });
    for (const b of [{ action: "pause" }, { lane_id: "a b", action: "pause" }, { lane_id: "a", action: "kill" }, { lane_id: "a", action: "pause", reason: 1 }]) expect(validateControl(b).ok).toBe(false);
  });
  it("merges settings deeply and ignores read-only and unknown fields", () => {
    const m = mergeFleetSettings(S, { desk_dim_start_hour: 23, relay_token_set: true, relay_token: "secret", alert_prefs: { low_credit_threshold_usd: 9 } }, HOSTS);
    expect(m).toEqual({ ok: true, value: { ...S, desk_dim_start_hour: 23, alert_prefs: { ...S.alert_prefs, low_credit_threshold_usd: 9 } } });
  });
  it("rejects invalid settings, including URLs that would leak the token", () => {
    for (const p of [{ relay_url: "https://evil.example" }, { relay_url: "http://live-minimap-ak.fly.dev" }, { lane_feed_url: "https://u:p@live-minimap-ak.fly.dev" }, { desk_dim_end_hour: 24 },
      { controls_enabled: "yes" }, { lane_feed_poll_sec: 1 }, { alert_prefs: [] }, { alert_prefs: { high_pace_threshold_pct: 0 } }]) expect(mergeFleetSettings(S, p, HOSTS).ok).toBe(false);
  });
  it("dims overnight across midnight", () => {
    expect([21, 22, 23, 0, 6, 7].map((h) => isDeskNight(h, 22, 7))).toEqual([false, true, true, true, true, false]);
    expect(isDeskNight(5, 5, 5)).toBe(false);
    expect(etHour(NOW)).toBe(10);
    expect(deskBrightness(S, NOW)).toBe(1);
    expect(deskBrightness(S, new Date("2026-12-29T05:00:00Z"))).toBe(0.35);
    expect(deskBrightness({ ...S, desk_night_dimming: false }, NOW, 23)).toBe(1);
  });
  it("shifts pixels each minute within bounds", () => {
    const p = Array.from({ length: 9 }, (_, i) => burnInShift(new Date(i * 60000)));
    expect(new Set(p.map((x) => `${x.x},${x.y}`)).size).toBe(9);
    expect(p.every((x) => Math.abs(x.x) <= 3 && Math.abs(x.y) <= 3)).toBe(true);
    expect(burnInShift(NOW, false)).toEqual({ x: 0, y: 0 });
  });
  it("validates review packets", () => {
    const ok = { title: "T", notes: "", image_a: "data:image/png;base64,AAAA", image_b: null, annotations: [{ x: 1 }], status: "needs_fix" };
    expect(validateReview(ok)).toEqual({ ok: true, value: ok });
    expect(validateReview({ title: "T", notes: "n" })).toEqual({ ok: true, value: { title: "T", notes: "n" } });
    for (const p of [{ title: " " }, { notes: undefined }, { status: "done" }, { image_a: "data:image/svg+xml;base64,AAAA" }, { image_a: "javascript:x" }, { id: "../x" }, { annotations: {} },
      { image_b: `data:image/png;base64,${"A".repeat(MAX_REVIEW_IMAGE_CHARS)}` }, { annotations: ["x".repeat(70_000)] }]) expect(validateReview({ ...ok, ...p }).ok).toBe(false);
  });
});

describe("buildFleetStatus", () => {
  const t: FleetTelemetry = { settings: S, beats: BEATS, accounts: [acct({ account_id: "claude" })], usage: [], alertStates: [], controlLog: [], relay: { status: "unconfigured", snapshot: null }, laneFeed: { status: "unconfigured", events: null } };
  it("falls back to Alena telemetry with nothing active to report", () => {
    const s = buildFleetStatus(t, NOW);
    expect(s).toMatchObject({ relay_configured: false, relay_status: "unconfigured", overview: { active_lanes: 1, total_lanes: 3, active_alerts: 0, best_lane: "claude" } });
    expect(s.lane_feed).toHaveLength(3);
  });
  it("uses relay lanes when connected", () => {
    const s = buildFleetStatus({ ...t, accounts: [], relay: { status: "connected", snapshot: parseRelaySnapshot(SNAPSHOT, NOW) } }, NOW);
    expect(s.lanes.map((l) => l.id)).toEqual(["b", "a"]);
    expect(s.overview.blocked_lanes).toBe(1);
    expect(s.burn.pacers[0].used_pct).toBe(46);
    expect(s.alerts.map((a) => a.key)).toEqual(expect.arrayContaining(["lane:b:blocked", "relay:x"]));
  });
});

describe("routes", () => {
  const KEY = "ingest-key";
  const req = (path: string, method = "GET", body?: unknown, auth = true) => new Request(`https://alena.example.com/api/fleet/${path}`, {
    method, headers: auth ? { authorization: `Bearer ${KEY}` } : {}, body: body === undefined ? undefined : JSON.stringify(body) });
  const fetchMock = vi.fn<typeof fetch>();
  const reply = (body: unknown, status = 200) => fetchMock.mockImplementation(async () => new Response(JSON.stringify(body), { status }));
  const stored = (settings: unknown) => (q: string) => (q.includes("FROM fleet_settings") ? [{ settings }] : q.includes("INSERT INTO fleet_lane_control_log") ? [{ id: 7 }] : []);
  beforeEach(() => {
    calls.length = 0; router = () => []; fetchMock.mockReset(); vi.stubGlobal("fetch", fetchMock); vi.spyOn(console, "error").mockImplementation(() => {});
    vi.stubEnv("INGEST_API_KEY", KEY);
    for (const k of ["INGEST_HMAC_SECRET", "SESSION_SECRET", "FLEET_RELAY_URL", "FLEET_RELAY_TOKEN", "LANE_FEED_URL", "LANE_FEED_TOKEN"]) vi.stubEnv(k, "");
  });
  afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); vi.restoreAllMocks(); });

  it("rejects unauthenticated calls before touching the database", async () => {
    const res = await Promise.all([statusRoute.GET(req("status", "GET", undefined, false)), lanesRoute.GET(req("lanes", "GET", undefined, false)), feedRoute.GET(req("lane-feed", "GET", undefined, false)),
      alertsRoute.GET(req("alerts", "GET", undefined, false)), alertsRoute.POST(req("alerts", "POST", {}, false)), settingsRoute.GET(req("settings", "GET", undefined, false)),
      settingsRoute.PUT(req("settings", "PUT", {}, false)), controlRoute.POST(req("control", "POST", {}, false)), reviewsRoute.GET(req("reviews", "GET", undefined, false)),
      reviewsRoute.POST(req("reviews", "POST", {}, false)), reviewsRoute.DELETE(req("reviews?id=a", "DELETE", undefined, false))]);
    expect(res.map((r) => r.status)).toEqual(Array(11).fill(401));
    expect(calls).toHaveLength(0);
  });
  it("status works without tokens or a database and makes no outbound call", async () => {
    router = () => { throw new Error("db down"); };
    const res = await statusRoute.GET(req("status"));
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ relay_status: "unconfigured", relay_configured: false, settings: { relay_token_set: false, controls_enabled: false } });
    expect(fetchMock).not.toHaveBeenCalled();
  });
  it("fetches the relay with the token and never returns it", async () => {
    vi.stubEnv("FLEET_RELAY_TOKEN", "relay-secret"); reply(SNAPSHOT);
    const text = await (await statusRoute.GET(req("status"))).text();
    expect(JSON.parse(text)).toMatchObject({ relay_status: "connected", settings: { relay_token_set: true } });
    expect(text).not.toContain("relay-secret");
    expect(fetchMock.mock.calls[0][0]).toBe("https://live-minimap-ak.fly.dev/fleet/v1/status");
    expect(fetchMock.mock.calls[0][1]).toMatchObject({ redirect: "error", headers: { Authorization: "Bearer relay-secret" } });
  });
  it("falls back when the relay fails", async () => {
    vi.stubEnv("FLEET_RELAY_TOKEN", "x"); fetchMock.mockRejectedValue(new Error("timeout"));
    router = (q) => (q.includes("machine_heartbeats") ? [{ machine_id: "studio", last_seen: new Date(), is_leader: true }] : []);
    const b = await (await lanesRoute.GET(req("lanes?status=running"))).json();
    expect(b.lanes.map((l: FleetLane) => l.id)).toEqual(["watcher-studio"]);
    expect((await (await feedRoute.GET(req("lane-feed"))).json()).source).toBe("alena_telemetry");
  });
  it("reads the lane feed when configured", async () => {
    vi.stubEnv("LANE_FEED_TOKEN", "x"); reply({ events: [{ id: "1", lane_id: "l", machine: "m1", engine: "claude", state: "done", updated_at: at(-1) }] });
    expect(await (await feedRoute.GET(req("lane-feed"))).json()).toMatchObject({ source: "lane_feed", events: [{ id: "1", event_type: "completed" }] });
  });
  it("normalizes relay URLs and allows env hosts", () => {
    for (const u of ["https://r.dev", "https://r.dev/fleet/", "https://r.dev/fleet/v1/status"]) expect(relayEndpoint(u, "control")).toBe("https://r.dev/fleet/v1/control");
    vi.stubEnv("FLEET_RELAY_URL", "https://r.dev");
    expect(allowedFleetHosts()).toEqual([...HOSTS, "r.dev"]);
  });

  const control = async () => { const r = await controlRoute.POST(req("control", "POST", { lane_id: "a", action: "pause" })); return [r.status, await r.json()] as const; };
  it("audits but does not forward controls that are disabled or unconfigured", async () => {
    expect(await control()).toMatchObject([403, { ok: false, status: "disabled", forwarded_to_relay: false }]);
    router = stored({ controls_enabled: true });
    expect(await control()).toMatchObject([503, { ok: false, status: "unconfigured", forwarded_to_relay: false }]);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(calls.filter((c) => c.text.includes("INSERT INTO fleet_lane_control_log"))).toHaveLength(2);
  });
  it("forwards controls and reports the relay's answer honestly", async () => {
    vi.stubEnv("FLEET_RELAY_TOKEN", "x"); router = stored({ controls_enabled: true });
    reply({ accepted: true, dryRun: false }, 202);
    expect(await control()).toMatchObject([200, { ok: true, lane_id: "a", action: "pause", status: "accepted", forwarded_to_relay: true }]);
    expect(JSON.parse(String(fetchMock.mock.calls[0][1]!.body))).toMatchObject({ action: "pause", laneId: "a", requestId: expect.any(String), ts: expect.any(String) });
    expect(calls.at(-1)!.values).toEqual([true, "accepted", "The relay accepted pause.", 7]);
    reply({ accepted: true, dryRun: true }, 202); expect(await control()).toMatchObject([200, { status: "dry_run" }]);
    reply({ accepted: false }, 202); expect(await control()).toMatchObject([502, { ok: false, status: "rejected" }]);
    reply({}, 405); expect(await control()).toMatchObject([501, { ok: false, status: "unsupported" }]);
    fetchMock.mockRejectedValue(new Error("timeout")); expect(await control()).toMatchObject([504, { ok: false, status: "unreachable" }]);
  });
  it("does not forward a control it cannot audit", async () => {
    vi.stubEnv("FLEET_RELAY_TOKEN", "x");
    router = (q) => { if (q.includes("INSERT INTO fleet_lane_control_log")) throw new Error("db down"); return stored({ controls_enabled: true })(q); };
    await expect(control()).rejects.toThrow("db down");
    expect(fetchMock).not.toHaveBeenCalled();
  });
  it("saves alert actions", async () => {
    const b = await (await alertsRoute.POST(req("alerts", "POST", { key: "k", action: "snooze_1h" }))).json();
    expect(b).toMatchObject({ ok: true, key: "k", state: "snoozed" });
    expect(Math.abs(Date.parse(b.snoozed_until) - Date.now() - 3600_000)).toBeLessThan(5000);
    expect((await alertsRoute.POST(req("alerts", "POST", { key: "k", action: "x" }))).status).toBe(400);
  });
  it("merges settings with what is stored and refuses to overwrite after a failed read", async () => {
    router = stored({ desk_dim_start_hour: 20, relay_url: "https://gone.example", controls_enabled: true });
    const b = await (await settingsRoute.PUT(req("settings", "PUT", { desk_dim_end_hour: 6 }))).json();
    expect(b.settings).toMatchObject({ desk_dim_start_hour: 20, desk_dim_end_hour: 6, controls_enabled: true, relay_url: S.relay_url });
    const saved = JSON.parse(String(calls.find((c) => c.text.includes("INSERT INTO fleet_settings"))!.values[0]));
    expect(saved).not.toHaveProperty("relay_token_set");
    expect((await settingsRoute.PUT(req("settings", "PUT", { relay_url: "https://evil.example" }))).status).toBe(400);
    calls.length = 0; router = () => { throw new Error("db down"); };
    await expect(settingsRoute.PUT(req("settings", "PUT", { desk_dim_end_hour: 6 }))).rejects.toThrow("db down");
    expect(calls.some((c) => c.text.includes("INSERT"))).toBe(false);
  });
  it("creates, lists and deletes reviews", async () => {
    const dbRow = { id: "r1", title: "T", notes: "n", status: "open", image_a: null, image_b: null, annotations: [], created_at: NOW, updated_at: NOW };
    router = (q) => (q.includes("fleet_review_items") ? [dbRow] : []);
    expect(await (await reviewsRoute.POST(req("reviews", "POST", { title: "T", notes: "n" }))).json()).toMatchObject({ ok: true, review: { id: "r1", created_at: NOW.toISOString() } });
    expect((await (await reviewsRoute.GET(req("reviews"))).json()).reviews).toHaveLength(1);
    expect(await (await reviewsRoute.DELETE(req("reviews?id=r1", "DELETE"))).json()).toEqual({ ok: true, id: "r1" });
    router = () => [];
    expect((await reviewsRoute.DELETE(req("reviews?id=nope", "DELETE"))).status).toBe(404);
    expect((await reviewsRoute.DELETE(req("reviews", "DELETE"))).status).toBe(400);
  });
});
