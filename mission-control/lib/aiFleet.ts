/** Round 8: AI fleet pure logic (no I/O). */
import { todayEt } from "./http";
import { FIRST_SYNC_GRACE_MINUTES, OPEN_SECS, addDays, closeSecs, etClock, etInstant, isTradingDay, latestSession } from "./marketCalendar";

export type AiAccountStatus = "ok" | "low" | "needs_reauth" | "stale" | "unknown";
export type AiAccountWindow = { name: string; remaining_pct: number | null; resets_at: string | null };
export type AiDailyPoint = { date: string; used_pct: number; spend_usd: number; credits_used: number };
export type AiReauthSession = {
  id: string; account_id: string; status: string; verification_url: string | null; user_code: string | null;
  instructions: string | null; collector_machine: string | null; requested_at: string; expires_at: string | null; updated_at: string;
};
export type AiFleetAccount = {
  account_id: string; display_name: string; provider: string; models: string[]; billing_mode: string;
  monthly_cost_usd: number; status: AiAccountStatus; effective_status?: AiAccountStatus;
  remaining_pct: number | null; balance_usd: number | null; credits_remaining: number | null;
  primary_window: string | null; windows: AiAccountWindow[]; resets_at: string | null; source: string;
  collector_machine: string | null; detail: string | null; is_primary: boolean; last_synced_at: string;
  updated_at?: string; sparkline?: AiDailyPoint[]; reauth?: AiReauthSession | null;
};
export type BestAvailableLane = { account_id: string; display_name: string; reason: string } | null;
export type AiSpendSummary = {
  paid_api_month_usd: number; flat_subs_month_usd: number; total_ai_month_usd: number;
  trading_pnl_month_usd: number | null; net_after_ai_usd: number | null; deepseek_balance_usd: number | null;
};
export type AiFleetResponse = {
  accounts: AiFleetAccount[]; best_lane: BestAvailableLane; spend: AiSpendSummary;
  sync: { pending: boolean; last_requested_at: string | null; cooldown_remaining_sec: number };
  pending_reauth: AiReauthSession[]; alerts: AiAlert[]; generated_at: string;
};
export type HealthLevel = "green" | "amber" | "red";
export type HealthJumpTarget = { tab: "Fleet" | "Portfolio"; subtab?: "ai-fleet" | "machines"; account_id?: string; reason: string };
export type HealthPillar = { name: "Watchers" | "Robinhood Sync" | "AI Accounts"; level: HealthLevel; detail: string; jump_target: HealthJumpTarget | null };
export type SystemHealthSummary = { overall: HealthLevel; pillars: HealthPillar[]; jump_target: HealthJumpTarget | null; generated_at: string; machines?: MachineHealth[]; stale_machine_alerts?: StaleMachineAlert[] };
export type AiAlert = { key: string; account_id: string; status: string; title: string; body: string };

export const SYNC_COOLDOWN_SECONDS = 60;
export const DEEPSEEK_LOW_BALANCE_USD = 5;
export const PRIMARY_LANE_LOW_PCT = 15;
export const ACCOUNT_STALE_MINUTES = 90;
export const ALERT_COOLDOWN_MS = 6 * 3600 * 1000;
export const HEARTBEAT_STALE_SECONDS = 180;
export const ROBINHOOD_STALE_MINUTES = 30;

const ms = (v: string | null | undefined) => (v ? Date.parse(v) : NaN);
const isDeepseek = (a: Pick<AiFleetAccount, "account_id" | "provider">) => a.account_id === "deepseek" || a.provider.toLowerCase() === "deepseek";

export function computeEffectiveStatus(a: AiFleetAccount, now: Date): AiAccountStatus {
  if (a.status === "needs_reauth") return "needs_reauth";
  const synced = ms(a.last_synced_at);
  if (a.status === "ok" && (!Number.isFinite(synced) || now.getTime() - synced > ACCOUNT_STALE_MINUTES * 60000)) return "stale";
  if (isDeepseek(a) && a.balance_usd != null && a.balance_usd < DEEPSEEK_LOW_BALANCE_USD) return "low";
  if (a.is_primary && a.remaining_pct != null && a.remaining_pct < PRIMARY_LANE_LOW_PCT) return "low";
  return a.status;
}

export function computeBestAvailableLane(accounts: AiFleetAccount[], now: Date): BestAvailableLane {
  const healthy = accounts.filter((a) => computeEffectiveStatus(a, now) === "ok");
  const pplx = healthy.find((a) => a.account_id === "perplexity_pro" && ((a.credits_remaining ?? 0) > 0 || (a.remaining_pct ?? 0) >= 20));
  if (pplx) return { account_id: pplx.account_id, display_name: pplx.display_name, reason: "Perplexity Pro healthy with headroom" };
  const pct = healthy.filter((a) => a.remaining_pct != null).sort((x, y) => (y.remaining_pct ?? 0) - (x.remaining_pct ?? 0))[0];
  if (pct) return { account_id: pct.account_id, display_name: pct.display_name, reason: `Highest headroom · ${Math.round(pct.remaining_pct ?? 0)}% left` };
  const ds = healthy.find((a) => isDeepseek(a) && (a.balance_usd ?? 0) >= 10);
  if (ds) return { account_id: ds.account_id, display_name: ds.display_name, reason: `Pay-as-you-go · $${(ds.balance_usd ?? 0).toFixed(2)} balance` };
  return null;
}

export function computeAlertTriggers(accounts: AiFleetAccount[]): AiAlert[] {
  const out: AiAlert[] = [];
  for (const a of accounts) {
    if (a.status === "needs_reauth") out.push({ key: `${a.account_id}:needs_reauth`, account_id: a.account_id, status: "needs_reauth", title: `${a.display_name} needs re-auth`, body: "Open Alena → Fleet → AI Fleet to re-auth on iPhone." });
    if (isDeepseek(a) && a.balance_usd != null && a.balance_usd < DEEPSEEK_LOW_BALANCE_USD) out.push({ key: `${a.account_id}:low_balance`, account_id: a.account_id, status: "low_balance", title: "DeepSeek balance low", body: `Balance $${a.balance_usd.toFixed(2)} (< $${DEEPSEEK_LOW_BALANCE_USD}). Top up soon.` });
    if (a.is_primary && a.remaining_pct != null && a.remaining_pct < PRIMARY_LANE_LOW_PCT) out.push({ key: `${a.account_id}:low_quota`, account_id: a.account_id, status: "low_quota", title: `${a.display_name} quota low`, body: `${Math.round(a.remaining_pct)}% remaining (< ${PRIMARY_LANE_LOW_PCT}%).` });
  }
  return out;
}

export function computeSyncCooldownRemaining(lastRequestedAt: string | Date | null | undefined, now: Date): number {
  if (!lastRequestedAt) return 0;
  const t = lastRequestedAt instanceof Date ? lastRequestedAt.getTime() : Date.parse(lastRequestedAt);
  if (!Number.isFinite(t)) return 0;
  const left = Math.ceil(SYNC_COOLDOWN_SECONDS - (now.getTime() - t) / 1000);
  return Math.max(0, Math.min(SYNC_COOLDOWN_SECONDS, left));
}

type Beat = { machine_id: string; last_seen: string | Date | null; gaming_mode?: boolean | null };

// Optional standby machines (Dec 28, 2026).
/**
 * PROLED is an optional standby machine: it sleeps normally when unused, so an offline/stale PROLED must never
 * turn Watchers (or the System Health Dot) amber/red and must never raise a stale-machine alert, as long as the
 * primary machines (Studio, ROGSTER) follow their existing rules. Live DB ids are exactly 'studio' | 'rogster' | 'proled'
 * (machine_heartbeats CHECK constraint); matching is case-insensitive and tolerates a 'proled-*' / 'proled_*' suffix.
 */
export const OPTIONAL_STANDBY_MACHINES: readonly string[] = ["proled"];
export function isOptionalStandbyMachine(id: unknown): boolean {
  const s = String(id ?? "").trim().toLowerCase();
  return OPTIONAL_STANDBY_MACHINES.some((m) => s === m || s.startsWith(`${m}-`) || s.startsWith(`${m}_`));
}

export type MachineHealthStatus = "healthy" | "standby" | "stale";
export type MachineHealth = {
  machine_id: string; label: string; optional: boolean; standby: boolean; status: MachineHealthStatus;
  age_seconds: number | null; last_seen: string | null;
};
export type StaleMachineAlert = { key: string; machine_id: string; title: string; body: string };

const MACHINE_LABEL: Record<string, string> = { studio: "Studio", rogster: "ROGSTER", proled: "PROLED" };
const machineLabel = (id: string) => MACHINE_LABEL[id.trim().toLowerCase()] ?? id;
const beatAge = (v: string | Date | null | undefined, t: number) => (v == null ? Infinity : (t - new Date(v).getTime()) / 1000);
const isoOrNull = (v: string | Date | null | undefined) => {
  if (v == null) return null;
  const d = new Date(v);
  return Number.isFinite(d.getTime()) ? d.toISOString() : null;
};

/** Per-machine health for the UI: a stale/offline optional standby machine reads "standby" (neutral), never "stale". */
export function computeMachineHealth(heartbeats: Beat[], now: Date): MachineHealth[] {
  const t = now.getTime();
  return heartbeats.map((b) => {
    const a = beatAge(b.last_seen, t);
    const fresh = a <= HEARTBEAT_STALE_SECONDS;
    const optional = isOptionalStandbyMachine(b.machine_id);
    const standby = optional && !fresh;
    return {
      machine_id: String(b.machine_id), label: machineLabel(String(b.machine_id)), optional, standby,
      status: fresh ? "healthy" : standby ? "standby" : "stale",
      age_seconds: Number.isFinite(a) ? Math.max(0, Math.round(a)) : null, last_seen: isoOrNull(b.last_seen),
    };
  });
}

/**
 * Stale-machine alert candidates (APNs / ntfy). Optional standby machines (PROLED) are always skipped, so a sleeping
 * PROLED never produces a stale-watcher alert. Primary machines keep the existing 180 s heartbeat threshold.
 */
export function computeStaleMachineAlerts(heartbeats: Beat[], now: Date): StaleMachineAlert[] {
  const t = now.getTime();
  return heartbeats
    .filter((b) => !isOptionalStandbyMachine(b.machine_id) && beatAge(b.last_seen, t) > HEARTBEAT_STALE_SECONDS)
    .map((b) => {
      const id = String(b.machine_id);
      return { key: `machine:${id.trim().toLowerCase()}:stale`, machine_id: id, title: `${machineLabel(id)} watcher stale`,
        body: `${machineLabel(id)} heartbeat is older than ${HEARTBEAT_STALE_SECONDS}s.` };
    });
}
export function computeSystemHealth(input: { heartbeats: Beat[]; portfolioSyncedAt: string | Date | null; aiAccounts: AiFleetAccount[]; now: Date }): SystemHealthSummary {
  const { heartbeats, portfolioSyncedAt, aiAccounts, now } = input;
  const t = now.getTime();
  const age = (v: string | Date | null) => (v == null ? Infinity : (t - new Date(v).getTime()) / 1000);
  // Optional standby machines (PROLED) that are stale/offline are left out of the Watchers evaluation entirely.
  // A PROLED that is actively heartbeating still counts as live. Primary machines keep the exact previous rules.
  const machines = computeMachineHealth(heartbeats, now);
  const counted = heartbeats.filter((b) => !(isOptionalStandbyMachine(b.machine_id) && age(b.last_seen) > HEARTBEAT_STALE_SECONDS));
  const standbyCount = machines.filter((m) => m.standby).length;
  const fresh = counted.filter((b) => age(b.last_seen) <= HEARTBEAT_STALE_SECONDS);
  const stale = counted.filter((b) => age(b.last_seen) > HEARTBEAT_STALE_SECONDS);
  const machinesJump: HealthJumpTarget = { tab: "Fleet", subtab: "machines", reason: "Stale machine heartbeat" };
  const standbyNote = standbyCount ? " · PROLED standby" : "";
  const watchers: HealthPillar = !counted.length || !fresh.length
    ? { name: "Watchers", level: "red", detail: (counted.length ? "All heartbeats stale" : heartbeats.length ? "No primary heartbeats" : "No heartbeats") + standbyNote, jump_target: machinesJump }
    : stale.length
      ? { name: "Watchers", level: "amber", detail: `${stale.map((b) => b.machine_id).join(", ")} stale${standbyNote}`, jump_target: machinesJump }
      : { name: "Watchers", level: "green", detail: `${fresh.length} machine${fresh.length === 1 ? "" : "s"} live${standbyNote}`, jump_target: null };
  const robinhood = robinhoodSyncPillar(portfolioSyncedAt, now);
  const eff = aiAccounts.map((a) => ({ a, s: computeEffectiveStatus(a, now) }));
  const reauth = eff.find((x) => x.s === "needs_reauth");
  const dsLow = aiAccounts.find((a) => isDeepseek(a) && a.balance_usd != null && a.balance_usd < DEEPSEEK_LOW_BALANCE_USD);
  const amberAi = eff.find((x) => x.s === "low" || x.s === "stale");
  const ai: HealthPillar = reauth
    ? { name: "AI Accounts", level: "amber", detail: `${reauth.a.display_name} needs re-auth`, jump_target: { tab: "Fleet", subtab: "ai-fleet", account_id: reauth.a.account_id, reason: "Re-auth needed" } }
    : dsLow
      ? { name: "AI Accounts", level: "amber", detail: `DeepSeek $${(dsLow.balance_usd ?? 0).toFixed(2)} left`, jump_target: { tab: "Fleet", subtab: "ai-fleet", account_id: dsLow.account_id, reason: "DeepSeek balance low" } }
      : amberAi
        ? { name: "AI Accounts", level: "amber", detail: `${amberAi.a.display_name} ${amberAi.s}`, jump_target: { tab: "Fleet", subtab: "ai-fleet", account_id: amberAi.a.account_id, reason: `AI lane ${amberAi.s}` } }
        : { name: "AI Accounts", level: aiAccounts.length ? "green" : "amber", detail: aiAccounts.length ? `${aiAccounts.length} accounts OK` : "No accounts synced", jump_target: aiAccounts.length ? null : { tab: "Fleet", subtab: "ai-fleet", reason: "No AI accounts" } };
  const pillars = [watchers, robinhood, ai];
  const overall: HealthLevel = pillars.some((p) => p.level === "red") ? "red" : pillars.some((p) => p.level === "amber") ? "amber" : "green";
  const order = [ai, watchers, robinhood];
  const jump = order.find((p) => p.level === "red")?.jump_target ?? order.find((p) => p.level === "amber")?.jump_target ?? null;
  return { overall, pillars, jump_target: jump, generated_at: now.toISOString(), machines, stale_machine_alerts: computeStaleMachineAlerts(heartbeats, now) };
}

type UsageRow = { account_id: string; usage_date: string | Date; used_pct?: unknown; spend_usd?: unknown; credits_used?: unknown };
const dateKey = (d: string | Date) => (d instanceof Date ? d.toISOString().slice(0, 10) : String(d).slice(0, 10));
export function buildSevenDaySparkline(rows: UsageRow[], accountId: string, now: Date): AiDailyPoint[] {
  const by = new Map(rows.filter((r) => r.account_id === accountId).map((r) => [dateKey(r.usage_date), r]));
  const today = todayEt(now);
  const base = Date.parse(`${today}T12:00:00Z`);
  return Array.from({ length: 7 }, (_, i) => {
    const date = new Date(base - (6 - i) * 86400000).toISOString().slice(0, 10);
    const r = by.get(date);
    return { date, used_pct: Number(r?.used_pct ?? 0) || 0, spend_usd: Number(r?.spend_usd ?? 0) || 0, credits_used: Number(r?.credits_used ?? 0) || 0 };
  });
}

const r2 = (n: number) => Math.round(n * 100) / 100;
export function computeSpendSummary(accounts: AiFleetAccount[], tradingPnlMonthUsd: number | null): AiSpendSummary {
  let paid = 0, flat = 0;
  for (const a of accounts) {
    const monthSpend = a.sparkline ? a.sparkline.reduce((s, p) => s + p.spend_usd, 0) : 0;
    if (a.billing_mode === "flat") flat += a.monthly_cost_usd || 0;
    else paid += Math.max(a.monthly_cost_usd || 0, monthSpend);
  }
  const ds = accounts.find(isDeepseek);
  const total = r2(paid + flat);
  return {
    paid_api_month_usd: r2(paid), flat_subs_month_usd: r2(flat), total_ai_month_usd: total,
    trading_pnl_month_usd: tradingPnlMonthUsd, net_after_ai_usd: tradingPnlMonthUsd == null ? null : r2(tradingPnlMonthUsd - total),
    deepseek_balance_usd: ds?.balance_usd ?? null,
  };
}

export function formatResetCountdown(resetsAt: string | null | undefined, now: Date): string {
  const t = ms(resetsAt);
  if (!Number.isFinite(t)) return "Reset unknown";
  const s = Math.floor((t - now.getTime()) / 1000);
  if (s <= 0) return "Resetting now";
  const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60);
  return d ? `Resets in ${d}d ${h}h` : `Resets in ${h}h ${m}m`;
}


/** Minutes after the 9:30 ET open before a missing first push of the day counts as overdue. */
export const ROBINHOOD_OPEN_GRACE_MINUTES = FIRST_SYNC_GRACE_MINUTES;

const etSyncFmt = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
/** "Mon, Dec 28, 3:16 PM ET" */
export function formatEtSync(at: string | Date): string {
  return `${etSyncFmt.format(new Date(at)).replace(/\u202f/g, " ")} ET`;
}

function previousTradingDay(date: string): string {
  let d = addDays(date, -1);
  while (!isTradingDay(d)) d = addDays(d, -1);
  return d;
}

/**
 * Market-aware Robinhood sync health. The Brokerage Manager only pushes during market hours, so outside
 * regular hours (premarket, after the close, weekends, holidays) the last push from the latest session is OK.
 * During the session a push is overdue when it is older than ROBINHOOD_STALE_MINUTES; right after the 9:30 open
 * the prior session's last push stays OK for ROBINHOOD_OPEN_GRACE_MINUTES.
 */
export function robinhoodSyncPillar(portfolioSyncedAt: string | Date | null, now: Date): HealthPillar {
  const rhJump: HealthJumpTarget = { tab: "Portfolio", reason: "Robinhood sync stale" };
  const name = "Robinhood Sync" as const;
  const syncMs = portfolioSyncedAt == null ? NaN : new Date(portfolioSyncedAt).getTime();
  if (!Number.isFinite(syncMs)) return { name, level: "red", detail: "Never synced", jump_target: rhJump };
  const { date, secs } = etClock(now);
  const inSession = isTradingDay(date) && secs >= OPEN_SECS && secs < closeSecs(date);
  const session = latestSession(now);
  const sessionOpen = etInstant(session, OPEN_SECS);
  const priorOpen = etInstant(previousTradingDay(session), OPEN_SECS);
  const stamp = formatEtSync(portfolioSyncedAt as string | Date);
  const rel = formatRelativeSync(new Date(syncMs).toISOString(), now);
  if (!inSession) {
    if (syncMs >= sessionOpen) {
      const sessionClose = etInstant(session, closeSecs(session));
      const beforeCloseMins = (sessionClose - syncMs) / 60000;
      if (beforeCloseMins > ROBINHOOD_STALE_MINUTES * 4)
        return { name, level: "red", detail: `Sync stopped ${stamp} (before close)`, jump_target: rhJump };
      if (beforeCloseMins > ROBINHOOD_STALE_MINUTES * 2)
        return { name, level: "amber", detail: `Sync stopped ${stamp} (before close)`, jump_target: rhJump };
      return { name, level: "green", detail: `Last sync ${stamp} (market closed)`, jump_target: null };
    }
    // Nothing arrived during the latest session: that was a real miss, keep flagging it.
    return { name, level: syncMs >= priorOpen ? "amber" : "red", detail: `Last sync ${rel} (missed the ${session} session)`, jump_target: rhJump };
  }
  if (syncMs >= sessionOpen) {
    const mins = (now.getTime() - syncMs) / 60000;
    if (mins > ROBINHOOD_STALE_MINUTES * 4) return { name, level: "red", detail: `Last sync ${rel}`, jump_target: rhJump };
    if (mins > ROBINHOOD_STALE_MINUTES) return { name, level: "amber", detail: `Last sync ${rel}`, jump_target: rhJump };
    return { name, level: "green", detail: "Synced recently", jump_target: null };
  }
  const sinceOpen = (now.getTime() - sessionOpen) / 60000;
  if (sinceOpen <= ROBINHOOD_OPEN_GRACE_MINUTES && syncMs >= priorOpen)
    return { name, level: "green", detail: `Last sync ${stamp} (awaiting today's first sync)`, jump_target: null };
  if (sinceOpen <= ROBINHOOD_STALE_MINUTES * 4 && syncMs >= priorOpen)
    return { name, level: "amber", detail: `Last sync ${rel} (no sync yet today)`, jump_target: rhJump };
  return { name, level: "red", detail: `Last sync ${rel} (no sync yet today)`, jump_target: rhJump };
}

export function formatRelativeSync(lastSyncedAt: string | null | undefined, now: Date): string {
  const t = ms(lastSyncedAt);
  if (!Number.isFinite(t)) return "never";
  const s = Math.max(0, Math.floor((now.getTime() - t) / 1000));
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)}m ago`;
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  return `${Math.floor(s / 86400)}d ago`;
}

export type ReauthSupport = { supported: true; method: "cli_device_login"; instructions: string } | { supported: false; method: "manual"; verification_url: string | null; instructions: string };
const CLI = new Set(["perplexity_pro", "claude", "codex_plus", "codex_biz1", "codex_biz2", "agy"]);
const MANUAL: Record<string, [string, string]> = {
  deepseek: ["https://platform.deepseek.com/top_up", "DeepSeek is API-key billed. Top up the balance in Safari; no re-login needed."],
  xultra: ["https://x.com/i/premium_sign_up", "X Premium/Grok must be renewed in Safari; collector cannot log in for you."],
  gemini: ["https://gemini.google.com/", "Sign in to Gemini in Safari."],
};
export function defaultReauthSupport(accountId: string): ReauthSupport {
  if (CLI.has(accountId)) return { supported: true, method: "cli_device_login", instructions: "Studio collector will start a device/web login. Open the link on iPhone and enter the code." };
  const m = MANUAL[accountId];
  return { supported: false, method: "manual", verification_url: m?.[0] ?? null, instructions: m?.[1] ?? "This account must be re-authenticated manually on its provider site." };
}

/** Accounts whose credentials or manual file exist only on the Linux box (mirror of BOX_ACCOUNTS in watcher/ai_fleet.py). */
export const BOX_OWNED_ACCOUNTS: readonly string[] = ["claude", "codex_biz2", "xultra"];
export const STANDBY_TAKEOVER_MINUTES = 20;

/** Collector identity: per-row first, then the top-level ids that older watchers send. */
export function collectorOf(row: Record<string, unknown>, body: Record<string, unknown>): string | null {
  for (const v of [row.collector_machine, body.collector_machine, body.machine_id])
    if (typeof v === "string" && v.trim()) return v.trim().toLowerCase();
  return null;
}

/**
 * Row ownership. Box accounts are written only by the box. Studio owns the rest; any other collector may write one only
 * when Studio's row has not been written for STANDBY_TAKEOVER_MINUTES. Liveness uses the server-side updated_at, not
 * collector clocks. A collector also cannot replace its own row with an older observation (e.g. after a restart).
 */
export function shouldAcceptAccountRow(
  accountId: string, machine: string | null, lastSyncedAt: string,
  stored: { collector_machine?: unknown; last_synced_at?: unknown; updated_at?: unknown } | undefined, now: Date,
): boolean {
  const owner = BOX_OWNED_ACCOUNTS.includes(accountId) ? "box" : "studio";
  const t = (v: unknown) => (v == null ? NaN : new Date(v as string).getTime());
  const storedBy = stored?.collector_machine == null ? null : String(stored.collector_machine).trim().toLowerCase();
  if (machine === owner) return !(storedBy === owner && Date.parse(lastSyncedAt) < t(stored?.last_synced_at));
  if (owner === "box") return false;
  return !(storedBy === owner && now.getTime() - t(stored?.updated_at) <= STANDBY_TAKEOVER_MINUTES * 60000);
}

/** Normalizes a DB/collector row into an AiFleetAccount. */
export function toAccount(r: Record<string, unknown>): AiFleetAccount {
  const n = (v: unknown) => (v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
  const iso = (v: unknown) => isoOrNull(v as string | Date | null);
  const STAT: AiAccountStatus[] = ["ok", "low", "needs_reauth", "stale", "unknown"];
  return {
    account_id: String(r.account_id), display_name: String(r.display_name ?? r.account_id), provider: String(r.provider ?? "unknown"),
    models: Array.isArray(r.models) ? r.models.map(String) : [], billing_mode: String(r.billing_mode ?? "flat"),
    monthly_cost_usd: n(r.monthly_cost_usd) ?? 0, status: STAT.includes(r.status as AiAccountStatus) ? (r.status as AiAccountStatus) : "unknown",
    remaining_pct: n(r.remaining_pct), balance_usd: n(r.balance_usd), credits_remaining: n(r.credits_remaining),
    primary_window: r.primary_window == null ? null : String(r.primary_window),
    windows: Array.isArray(r.windows) ? (r.windows as AiAccountWindow[]) : [], resets_at: iso(r.resets_at),
    source: String(r.source ?? "collector"), collector_machine: r.collector_machine == null ? null : String(r.collector_machine),
    detail: r.detail == null ? null : String(r.detail), is_primary: r.is_primary !== false,
    last_synced_at: iso(r.last_synced_at) ?? new Date(0).toISOString(), updated_at: iso(r.updated_at) ?? undefined,
  };
}
