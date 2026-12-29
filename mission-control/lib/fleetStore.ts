/** Fleet Manager port: Neon persistence and relay / lane-feed fetchers. Tokens stay server-side and are never returned. */
import { randomUUID } from "node:crypto";
import { toAccount } from "./aiFleet";
import { sql } from "./db";
import { isObj, str } from "./http";
import { ensureAiFleetSchema, ensureFleetManagerSchema, ensureTelemetrySchema } from "./migrate";
import {
  DEFAULT_FLEET_SETTINGS, DEFAULT_LANE_FEED_URL, DEFAULT_RELAY_URL, applyAlertAction, isAllowedFleetUrl, mergeFleetSettings, parseLaneFeed, parseRelaySnapshot,
  type AlertAction, type AlertState, type AlertStateRow, type ControlLogRow, type FleetBeat, type FleetControlResponse, type FleetLaneEvent,
  type FleetManagerSettings, type FleetReviewItem, type FleetTelemetry, type FleetUsageRow, type LaneAction, type RelaySnapshot, type RelayStatus,
  type Result, type ReviewInput, type ReviewStatus,
} from "./fleetManager";

type R = Record<string, unknown>;
export const FLEET_FETCH_TIMEOUT_MS = 4000;
const iso = (v: unknown) => new Date(v as string).toISOString();

/** Reads degrade to a fallback (logged) so one missing table or a DB blip never blanks the whole page. */
async function safe<T>(label: string, p: () => Promise<T>, fallback: T): Promise<T> {
  try { return await p(); } catch (e) {
    console.error(`[fleet:${label}]`, e instanceof Error ? e.message : e);
    return fallback;
  }
}

// ---------------------------------------------------------------- settings
const relayToken = () => str(process.env.FLEET_RELAY_TOKEN);
const laneFeedToken = () => str(process.env.LANE_FEED_TOKEN);
const envRelayUrl = () => str(process.env.FLEET_RELAY_URL) ?? DEFAULT_RELAY_URL;
const envLaneFeedUrl = () => str(process.env.LANE_FEED_URL) ?? DEFAULT_LANE_FEED_URL;

/** Hosts that may receive server tokens: the built-in defaults plus whatever the deployment's env vars name. */
export function allowedFleetHosts(): string[] {
  return [...new Set([DEFAULT_RELAY_URL, DEFAULT_LANE_FEED_URL, envRelayUrl(), envLaneFeedUrl()].flatMap((u) => {
    try { return [new URL(u).host]; } catch { return []; }
  }))];
}
/** Accepts the origin, the `/fleet` mount or a full endpoint URL and returns `<origin>/fleet/v1/<path>`. */
export function relayEndpoint(base: string, path: "status" | "control"): string {
  const u = new URL(base);
  const mount = u.pathname.replace(/\/+$/, "").replace(/\/v1(\/(status|control))?$/, "").replace(/\/fleet$/, "");
  return `${u.origin}${mount}/fleet/v1/${path}`;
}

const withEnv = (stored: unknown): FleetManagerSettings => {
  const hosts = allowedFleetHosts();
  let s: FleetManagerSettings = { ...DEFAULT_FLEET_SETTINGS, relay_url: envRelayUrl(), lane_feed_url: envLaneFeedUrl() };
  // Field by field, so one stored value that is no longer valid cannot discard the rest.
  for (const [k, v] of Object.entries(isObj(stored) ? stored : {})) {
    const m = mergeFleetSettings(s, { [k]: v }, hosts);
    if (m.ok) s = m.value;
  }
  return { ...s, relay_token_set: relayToken() !== null };
};
async function readSettings(): Promise<FleetManagerSettings> {
  await ensureFleetManagerSchema();
  const rows = (await sql()`SELECT settings FROM fleet_settings WHERE id = 'default'`) as R[];
  return withEnv(rows[0]?.settings);
}
export const loadFleetSettings = () => safe("settings", readSettings, withEnv(null));

export async function saveFleetSettings(patch: R): Promise<Result<FleetManagerSettings>> {
  const current = await readSettings(); // strict: a failed read must not overwrite stored settings with defaults
  const m = mergeFleetSettings(current, patch, allowedFleetHosts());
  if (!m.ok) return m;
  // Persist only what differs from the environment defaults, so later env changes still take effect.
  const { relay_token_set: _derived, relay_url, lane_feed_url, ...rest } = m.value;
  const stored = { ...rest, ...(relay_url !== envRelayUrl() ? { relay_url } : {}), ...(lane_feed_url !== envLaneFeedUrl() ? { lane_feed_url } : {}) };
  await sql()`INSERT INTO fleet_settings (id, settings, updated_at) VALUES ('default', ${JSON.stringify(stored)}::jsonb, now())
    ON CONFLICT (id) DO UPDATE SET settings = EXCLUDED.settings, updated_at = now()`;
  return m;
}

// ---------------------------------------------------------------- alert states
async function loadAlertStates(): Promise<AlertStateRow[]> {
  await ensureFleetManagerSchema();
  return (await sql()`SELECT alert_key, state, snoozed_until, updated_at FROM fleet_alert_states`) as AlertStateRow[];
}
export async function saveAlertAction(key: string, action: AlertAction, now = new Date()): Promise<{ state: AlertState; snoozed_until: string | null }> {
  const next = applyAlertAction(action, now);
  await ensureFleetManagerSchema();
  await sql()`INSERT INTO fleet_alert_states (alert_key, state, snoozed_until, updated_at) VALUES (${key}, ${next.state}, ${next.snoozed_until}, ${now.toISOString()})
    ON CONFLICT (alert_key) DO UPDATE SET state = EXCLUDED.state, snoozed_until = EXCLUDED.snoozed_until, updated_at = EXCLUDED.updated_at`;
  return next;
}

// ---------------------------------------------------------------- reviews
const toReview = (r: R): FleetReviewItem => ({
  id: String(r.id), title: String(r.title), notes: String(r.notes ?? ""), status: r.status as ReviewStatus, image_a: (r.image_a as string) ?? null,
  image_b: (r.image_b as string) ?? null, annotations: Array.isArray(r.annotations) ? r.annotations : [], created_at: iso(r.created_at), updated_at: iso(r.updated_at),
});
/** Newest reviews up to about 4 MB in total: images are inline and Vercel caps responses at 4.5 MB. */
export async function listReviews(): Promise<FleetReviewItem[]> {
  await ensureFleetManagerSchema();
  const rows = (await sql()`SELECT id, title, notes, status, image_a, image_b, annotations, created_at, updated_at FROM (
      SELECT *, SUM(octet_length(title) + octet_length(notes) + octet_length(annotations::text) + COALESCE(octet_length(image_a), 0) + COALESCE(octet_length(image_b), 0))
        OVER (ORDER BY updated_at DESC, id) AS running_bytes FROM fleet_review_items) t
    WHERE running_bytes <= 4000000 ORDER BY updated_at DESC, id LIMIT 100`) as R[];
  return rows.map(toReview);
}
/** Creates or updates. On update, fields that were not sent keep their stored value; an explicit null clears an image. */
export async function saveReview(v: ReviewInput): Promise<FleetReviewItem> {
  await ensureFleetManagerSchema();
  const annotations = v.annotations === undefined ? null : JSON.stringify(v.annotations);
  const rows = (await sql()`INSERT INTO fleet_review_items (id, title, notes, status, image_a, image_b, annotations)
    VALUES (${v.id ?? randomUUID()}, ${v.title}, ${v.notes}, ${v.status ?? "open"}, ${v.image_a ?? null}, ${v.image_b ?? null}, COALESCE(${annotations}::jsonb, '[]'::jsonb))
    ON CONFLICT (id) DO UPDATE SET title = EXCLUDED.title, notes = EXCLUDED.notes,
      status = CASE WHEN ${v.status !== undefined}::boolean THEN EXCLUDED.status ELSE fleet_review_items.status END,
      image_a = CASE WHEN ${v.image_a !== undefined}::boolean THEN EXCLUDED.image_a ELSE fleet_review_items.image_a END,
      image_b = CASE WHEN ${v.image_b !== undefined}::boolean THEN EXCLUDED.image_b ELSE fleet_review_items.image_b END,
      annotations = CASE WHEN ${v.annotations !== undefined}::boolean THEN EXCLUDED.annotations ELSE fleet_review_items.annotations END, updated_at = now()
    RETURNING *`) as R[];
  return toReview(rows[0]);
}
export async function deleteReview(id: string): Promise<boolean> {
  await ensureFleetManagerSchema();
  return ((await sql()`DELETE FROM fleet_review_items WHERE id = ${id} RETURNING id`) as R[]).length > 0;
}

// ---------------------------------------------------------------- relay + lane feed
/** Token-bearing request: allowed hosts only, no redirects, 4 s budget covering the body. */
async function request(url: string, token: string, init: RequestInit = {}): Promise<{ status: number; body: unknown }> {
  if (!isAllowedFleetUrl(url, allowedFleetHosts())) throw new Error("fleet host not allowed");
  const res = await fetch(url, { ...init, cache: "no-store", redirect: "error", signal: AbortSignal.timeout(FLEET_FETCH_TIMEOUT_MS),
    headers: { ...init.headers, Accept: "application/json", Authorization: `Bearer ${token}` } });
  const text = await res.text();
  let body: unknown = null;
  try { body = JSON.parse(text); } catch { /* non-JSON error page */ }
  return { status: res.status, body };
}

export async function fetchRelayStatus(s: FleetManagerSettings, now = new Date()): Promise<{ status: RelayStatus; snapshot: RelaySnapshot | null }> {
  const token = relayToken();
  if (!token) return { status: "unconfigured", snapshot: null };
  return safe<{ status: RelayStatus; snapshot: RelaySnapshot | null }>("relay", async () => {
    const r = await request(relayEndpoint(s.relay_url, "status"), token);
    const snapshot = r.status === 200 ? parseRelaySnapshot(r.body, now, s.controls_enabled) : null;
    if (!snapshot) throw new Error(`relay status ${r.status}`);
    return { status: "connected", snapshot };
  }, { status: "unreachable", snapshot: null });
}
export async function fetchLaneFeed(s: FleetManagerSettings): Promise<{ status: RelayStatus; events: FleetLaneEvent[] | null }> {
  const token = laneFeedToken();
  if (!token) return { status: "unconfigured", events: null };
  return safe<{ status: RelayStatus; events: FleetLaneEvent[] | null }>("lane-feed", async () => {
    const r = await request(s.lane_feed_url, token);
    const events = r.status === 200 ? parseLaneFeed(r.body) : null;
    if (!events) throw new Error(`lane feed status ${r.status}`);
    return { status: "connected", events };
  }, { status: "unreachable", events: null });
}

// ---------------------------------------------------------------- lane control
async function forwardControl(s: FleetManagerSettings, c: { lane_id: string; action: LaneAction }, now: Date): Promise<Pick<FleetControlResponse, "ok" | "forwarded_to_relay" | "status" | "message">> {
  if (!s.controls_enabled) return { ok: false, forwarded_to_relay: false, status: "disabled", message: "Lane controls are turned off in Fleet settings." };
  const token = relayToken();
  if (!token) return { ok: false, forwarded_to_relay: false, status: "unconfigured", message: "No relay token is configured, so the lane was not changed." };
  try {
    const r = await request(relayEndpoint(s.relay_url, "control"), token, { method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: c.action, laneId: c.lane_id, requestId: randomUUID(), ts: now.toISOString() }) });
    const body = isObj(r.body) ? r.body : {};
    if (r.status >= 200 && r.status < 300 && body.accepted === true) return body.dryRun === true
      ? { ok: true, forwarded_to_relay: true, status: "dry_run", message: "The relay accepted this as a dry run; the lane was not changed." }
      : { ok: true, forwarded_to_relay: true, status: "accepted", message: `The relay accepted ${c.action}.` };
    // The published v1 relay is read-only, so a missing control endpoint is an expected answer.
    if (r.status === 404 || r.status === 405) return { ok: false, forwarded_to_relay: true, status: "unsupported", message: "The relay has no control for this lane; nothing was changed." };
    return { ok: false, forwarded_to_relay: true, status: "rejected", message: `The relay did not accept ${c.action} (HTTP ${r.status}).` };
  } catch (e) {
    console.error("[fleet:control]", e instanceof Error ? e.message : e);
    // A timeout can happen after the relay acted, so do not claim the lane is unchanged.
    return { ok: false, forwarded_to_relay: false, status: "unreachable", message: "The relay did not answer. Check the lane before trying again." };
  }
}
/** Writes the audit row before forwarding, so no control can reach a machine without a record. */
export async function controlLane(c: { lane_id: string; action: LaneAction; reason: string | null }, now = new Date()): Promise<FleetControlResponse> {
  const settings = await readSettings();
  const rows = (await sql()`INSERT INTO fleet_lane_control_log (lane_id, action, reason, status, recorded_at)
    VALUES (${c.lane_id}, ${c.action}, ${c.reason}, 'requested', ${now.toISOString()}) RETURNING id`) as R[];
  const out = await forwardControl(settings, c, now);
  await safe("control-log", () => sql()`UPDATE fleet_lane_control_log SET forwarded_to_relay = ${out.forwarded_to_relay}, status = ${out.status}, message = ${out.message}
    WHERE id = ${rows[0]?.id}` as Promise<unknown>, null);
  return { ok: out.ok, lane_id: c.lane_id, action: c.action, forwarded_to_relay: out.forwarded_to_relay, status: out.status, message: out.message, recorded_at: now.toISOString() };
}

// ---------------------------------------------------------------- telemetry
/** Everything the status, lanes, lane-feed and alerts routes need. Read-only on Alena's existing tables. */
export async function loadFleetTelemetry(now = new Date()): Promise<FleetTelemetry> {
  const settings = await loadFleetSettings();
  await Promise.all([ensureTelemetrySchema(), ensureAiFleetSchema()]);
  const [beats, accounts, usage, alertStates, controlLog, relay, laneFeed] = await Promise.all([
    safe("heartbeats", async () => (await sql()`SELECT * FROM machine_heartbeats ORDER BY priority`) as FleetBeat[], []),
    safe("accounts", async () => ((await sql()`SELECT * FROM ai_fleet_accounts ORDER BY is_primary DESC, display_name`) as R[]).map(toAccount), []),
    safe("usage", async () => (await sql()`SELECT account_id, usage_date::text AS usage_date, spend_usd, credits_used, samples FROM ai_fleet_daily_usage
      WHERE usage_date >= (now() AT TIME ZONE 'America/New_York')::date - 7`) as FleetUsageRow[], []),
    safe("alert-states", loadAlertStates, []),
    safe("control-log", async () => (await sql()`SELECT id, lane_id, action, reason, status, message, recorded_at FROM fleet_lane_control_log ORDER BY recorded_at DESC LIMIT 25`) as ControlLogRow[], []),
    fetchRelayStatus(settings, now), fetchLaneFeed(settings),
  ]);
  return { settings, beats, accounts, usage, alertStates, controlLog, relay, laneFeed };
}
