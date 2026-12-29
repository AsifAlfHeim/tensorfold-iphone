"use client";
import { useCallback, useEffect, useRef, useState } from "react";

export interface FleetManagerSettings {
  relay_url: string;
  relay_token_set: boolean;
  controls_enabled: boolean;
  lane_feed_url: string;
  lane_feed_poll_sec: number;
  account_tap_action: "details" | "usage_url" | "prefer_app";
  desk_night_dimming: boolean;
  desk_dim_start_hour: number;
  desk_dim_end_hour: number;
  desk_burn_in_shift: boolean;
  alert_prefs: {
    mute_optional_standby: boolean;
    low_credit_threshold_usd: number;
    high_pace_threshold_pct: number;
    snooze_default_minutes: number;
  };
}
export interface Lane {
  id: string;
  name: string;
  engine: string;
  model: string;
  repo: string;
  branch: string;
  machine: string;
  status: "running" | "idle" | "paused" | "blocked" | "error" | "completed";
  task: string;
  started_at: string;
  updated_at: string;
  elapsed_sec: number;
  progress_pct: number;
  parent_id: string | null;
  depends_on: string[];
  tokens_used: number;
  cost_usd: number;
  can_control: boolean;
}
export interface LaneEvent {
  id: string;
  lane_id: string;
  lane_name: string;
  event_type: "started" | "progress" | "milestone" | "blocked" | "completed" | "control" | "error";
  message: string;
  timestamp: string;
  machine: string;
}
export interface FleetAlert {
  key: string;
  severity: "critical" | "warning" | "info";
  source: string;
  title: string;
  message: string;
  created_at: string;
  state: "active" | "acknowledged" | "snoozed";
  snoozed_until: string | null;
}
export interface FleetManagerStatusResponse {
  generated_at: string;
  relay_configured: boolean;
  relay_url: string;
  relay_status: "connected" | "unconfigured" | "unreachable";
  overview: {
    active_lanes: number;
    blocked_lanes: number;
    total_lanes: number;
    healthy_services: number;
    total_services: number;
    active_alerts: number;
    best_lane: string | null;
    sparkline_7d: { date: string; total_cost_usd: number; total_units: number }[];
  };
  burn: {
    period_days: number;
    daily: { date: string; cost_usd: number; units: number; by_account: Record<string, number> }[];
    pacers: {
      account_id: string;
      display_name: string;
      provider: string;
      used_pct: number;
      expected_pct: number;
      delta_pct: number;
      status: "under" | "on_track" | "hot" | "critical";
      reset_at: string | null;
      hours_until_reset: number | null;
      projected_end_pct: number;
      usage_url: string | null;
    }[];
  };
  lanes: Lane[];
  lane_feed: LaneEvent[];
  services: {
    id: string;
    name: string;
    kind: "service" | "routine";
    machine: string;
    status: "healthy" | "degraded" | "standby" | "down";
    uptime_pct: number;
    last_run_at: string | null;
    next_run_at: string | null;
    detail: string;
  }[];
  topology: {
    nodes: {
      id: string;
      label: string;
      role: "leader" | "standby" | "optional_standby" | "gaming" | "relay" | "down";
      status: "online" | "standby" | "gaming" | "offline";
      ip_or_host: string;
      badges: string[];
      cpu_pct: number | null;
      ram_pct: number | null;
      gpu_pct: number | null;
      x: number;
      y: number;
    }[];
    links: {
      id: string;
      from: string;
      to: string;
      label: string;
      kind: "tb5_rdma" | "tailscale" | "https_relay" | "lan";
      status: "active" | "standby" | "degraded" | "down";
      bandwidth_gbps: number | null;
      latency_ms: number | null;
    }[];
  };
  models: {
    id: string;
    name: string;
    provider: string;
    location: "local" | "cloud";
    host_or_account: string;
    status: "loaded" | "unloaded" | "available" | "rate_limited";
    vram_gb: number | null;
    context_k: number | null;
    quantization: string | null;
    speed_tps: number | null;
  }[];
  alerts: FleetAlert[];
  settings: FleetManagerSettings;
}
export type Fleet = FleetManagerStatusResponse;
export interface FleetReviewItem {
  id: string;
  title: string;
  notes: string;
  status?: "open" | "approved" | "needs_fix";
  image_a?: string | null;
  image_b?: string | null;
  annotations?: unknown[];
}
type Stamp = { generated_at: string };
interface Reads {
  status: Fleet;
  lanes: Stamp & { lanes: Lane[] };
  "lane-feed": Stamp & { events: LaneEvent[]; source: string };
  alerts: Stamp & { alerts: FleetAlert[] };
  settings: { settings: FleetManagerSettings };
  reviews: { reviews: FleetReviewItem[] };
}
interface Writes {
  control: [
    { lane_id: string; action: "pause" | "resume" | "restart"; reason?: string },
    {
      lane_id: string;
      action: string;
      forwarded_to_relay: boolean;
      status: string;
      message: string;
      recorded_at: string;
    },
  ];
  alerts: [
    { key: string; action: "acknowledge" | "snooze_1h" | "unsnooze" },
    { key: string; state: string; snoozed_until: string | null },
  ];
  settings: [Partial<FleetManagerSettings>, Reads["settings"]];
  reviews: [Omit<FleetReviewItem, "id"> & { id?: string }, { review: FleetReviewItem }];
}
async function request<T>(path: string, init: RequestInit): Promise<T> {
  const res = await fetch("/api/fleet/" + path, { cache: "no-store", ...init });
  const data = await res.json().catch(() => null);
  if (!res.ok || !data || data.ok === false)
    throw new Error(data?.message || data?.error || path + " request failed (" + res.status + ")");
  return data;
}
export function write<K extends keyof Writes>(path: K, body: Writes[K][0]) {
  return request<Writes[K][1] & { ok: boolean }>(path, {
    method: path === "settings" ? "PUT" : "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}
export const deleteReview = (id: string) =>
  request<{ ok: boolean; id: string }>("reviews?id=" + encodeURIComponent(id), { method: "DELETE" });
export function useFleet<K extends keyof Reads>(path: K, seconds = 0, enabled = true) {
  const [data, set] = useState<Reads[K]>(),
    [error, fail] = useState("");
  const current = useRef<AbortController | null>(null);
  const refresh = useCallback(async () => {
    const abort = new AbortController();
    current.current?.abort();
    current.current = abort;
    try {
      const value = await request<Reads[K]>(path, { signal: abort.signal });
      if (!abort.signal.aborted) {
        set(value);
        fail("");
      }
    } catch (e) {
      if (!abort.signal.aborted) fail(String(e));
    } finally {
      if (current.current === abort) current.current = null;
    }
  }, [path]);
  useEffect(() => {
    if (!enabled) return;
    void refresh();
    const timer =
      seconds > 0
        ? window.setInterval(
            () => {
              if (!document.hidden && !current.current) void refresh();
            },
            Math.max(1, seconds) * 1000,
          )
        : undefined;
    return () => {
      clearInterval(timer);
      current.current?.abort();
    };
  }, [refresh, seconds, enabled]);
  return { data, error, refresh };
}
export const tone = (state: string) =>
  /^(running|healthy|loaded|under|connected|online|on_track|completed|active)$/.test(state)
    ? "var(--ok)"
    : /^(error|down|offline|critical|unreachable|blocked)$/.test(state)
      ? "var(--bad)"
      : /^(warning|hot|degraded|gaming|rate_limited|paused)$/.test(state)
        ? "var(--warn)"
        : "var(--acc)";
export const when = (date: string | null) => (date ? new Date(date).toLocaleString() : "Not scheduled");
export const pct = (n: number) => Math.min(100, Math.max(0, n)) + "%";
export const money = (n: number) => "$" + n.toFixed(2);
export function useClock(ms = 1000) {
  const [now, set] = useState(0);
  useEffect(() => {
    set(Date.now());
    const id = setInterval(() => set(Date.now()), ms);
    return () => clearInterval(id);
  }, [ms]);
  return now;
}
