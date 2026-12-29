import { NextResponse } from "next/server";
import { sql } from "@/lib/db";
import { guardRead, isObj, num, readIngest, str, ts, todayEt } from "@/lib/http";
import { ensureAiFleetSchema } from "@/lib/migrate";
import { sendApnsAlert } from "@/lib/apns";
import {
  ALERT_COOLDOWN_MS, buildSevenDaySparkline, computeAlertTriggers, computeBestAvailableLane, computeEffectiveStatus,
  collectorOf, computeSpendSummary, computeSyncCooldownRemaining, shouldAcceptAccountRow, toAccount, type AiFleetResponse, type AiReauthSession,
} from "@/lib/aiFleet";

export const dynamic = "force-dynamic";
type R = Record<string, unknown>;
const iso = (v: unknown) => (v == null ? null : new Date(v as string).toISOString());
const toSession = (r: R): AiReauthSession => ({
  id: String(r.id), account_id: String(r.account_id), status: String(r.status), verification_url: (r.verification_url as string) ?? null,
  user_code: (r.user_code as string) ?? null, instructions: (r.instructions as string) ?? null, collector_machine: (r.collector_machine as string) ?? null,
  requested_at: iso(r.requested_at) ?? "", expires_at: iso(r.expires_at), updated_at: iso(r.updated_at) ?? "",
});

async function monthPnl(): Promise<number | null> {
  const db = sql();
  try {
    const rows = (await db`SELECT COALESCE(SUM(pnl),0) AS pnl, COUNT(*) AS n FROM portfolio_trades
      WHERE closed_at >= date_trunc('month', now() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York'`) as R[];
    if (Number(rows[0]?.n) > 0) return Number(rows[0].pnl);
  } catch { /* table may not exist */ }
  try {
    const rows = (await db`SELECT
      (SELECT total_equity FROM portfolio_history ORDER BY recorded_at DESC LIMIT 1) AS last,
      (SELECT total_equity FROM portfolio_history WHERE recorded_at >= date_trunc('month', now()) ORDER BY recorded_at ASC LIMIT 1) AS first`) as R[];
    if (rows[0]?.last != null && rows[0]?.first != null) return Math.round((Number(rows[0].last) - Number(rows[0].first)) * 100) / 100;
  } catch { /* ignore */ }
  return null;
}

export async function GET(req: Request) {
  const denied = guardRead(req);
  if (denied) return denied;
  await ensureAiFleetSchema();
  const db = sql(), now = new Date();
  const [accRows, usage, sessions, lastSync, pending] = (await Promise.all([
    db`SELECT * FROM ai_fleet_accounts ORDER BY is_primary DESC, display_name`,
    db`SELECT * FROM ai_fleet_daily_usage WHERE usage_date >= (now() AT TIME ZONE 'America/New_York')::date - 7`,
    db`SELECT DISTINCT ON (account_id) * FROM ai_fleet_reauth_sessions ORDER BY account_id, requested_at DESC`,
    db`SELECT requested_at FROM ai_fleet_sync_requests ORDER BY requested_at DESC LIMIT 1`,
    db`SELECT id FROM ai_fleet_sync_requests WHERE status IN ('pending','claimed') LIMIT 1`,
  ])) as R[][];
  const sess = new Map(sessions.map((s) => [String(s.account_id), toSession(s)]));
  const accounts = accRows.map((r) => {
    const a = toAccount(r);
    return { ...a, effective_status: computeEffectiveStatus(a, now), sparkline: buildSevenDaySparkline(usage as never[], a.account_id, now), reauth: sess.get(a.account_id) ?? null };
  });
  const lastAt = iso(lastSync[0]?.requested_at);
  const body: AiFleetResponse = {
    accounts, best_lane: computeBestAvailableLane(accounts, now), spend: computeSpendSummary(accounts, await monthPnl()),
    sync: { pending: pending.length > 0, last_requested_at: lastAt, cooldown_remaining_sec: computeSyncCooldownRemaining(lastAt, now) },
    pending_reauth: [...sess.values()].filter((s) => s.status === "pending" || s.status === "awaiting_user"),
    alerts: computeAlertTriggers(accounts), generated_at: now.toISOString(),
  };
  return NextResponse.json(body);
}

export async function POST(req: Request) {
  const r = await readIngest(req);
  if (r instanceof Response) return r;
  const b = r.body;
  await ensureAiFleetSchema();
  const db = sql(), today = todayEt();
  const list = Array.isArray(b.accounts) ? b.accounts.filter(isObj) : [];
  let upserted = 0, skipped = 0;
  for (const raw of list) {
    const id = str(raw.account_id);
    if (!id) continue;
    const now = new Date(), machine = collectorOf(raw, b);
    const observed = Math.min(Date.parse(ts(raw.last_synced_at) ?? now.toISOString()), now.getTime());
    const a = toAccount({ ...raw, collector_machine: machine, last_synced_at: new Date(observed).toISOString() });
    const prev = (await db`SELECT balance_usd, collector_machine, last_synced_at, updated_at FROM ai_fleet_accounts WHERE account_id = ${id}`) as R[];
    if (!shouldAcceptAccountRow(id, machine, a.last_synced_at, prev[0], now)) { skipped++; continue; }
    await db`INSERT INTO ai_fleet_accounts (account_id, display_name, provider, models, billing_mode, monthly_cost_usd, status,
        remaining_pct, balance_usd, credits_remaining, primary_window, windows, resets_at, source, collector_machine, detail, is_primary, last_synced_at, updated_at)
      VALUES (${id}, ${a.display_name}, ${a.provider}, ${JSON.stringify(a.models)}::jsonb, ${a.billing_mode}, ${a.monthly_cost_usd}, ${a.status},
        ${a.remaining_pct}, ${a.balance_usd}, ${a.credits_remaining}, ${a.primary_window}, ${JSON.stringify(a.windows)}::jsonb, ${a.resets_at},
        ${a.source}, ${a.collector_machine}, ${a.detail}, ${a.is_primary}, ${a.last_synced_at}, now())
      ON CONFLICT (account_id) DO UPDATE SET display_name = EXCLUDED.display_name, provider = EXCLUDED.provider, models = EXCLUDED.models,
        billing_mode = EXCLUDED.billing_mode, monthly_cost_usd = EXCLUDED.monthly_cost_usd, status = EXCLUDED.status,
        remaining_pct = EXCLUDED.remaining_pct, balance_usd = EXCLUDED.balance_usd, credits_remaining = EXCLUDED.credits_remaining,
        primary_window = EXCLUDED.primary_window, windows = EXCLUDED.windows, resets_at = EXCLUDED.resets_at, source = EXCLUDED.source,
        collector_machine = EXCLUDED.collector_machine, detail = EXCLUDED.detail, is_primary = EXCLUDED.is_primary,
        last_synced_at = EXCLUDED.last_synced_at, updated_at = now()`;
    const prevBal = num(prev[0]?.balance_usd);
    const spend = id === "deepseek" && prevBal != null && a.balance_usd != null && prevBal > a.balance_usd ? prevBal - a.balance_usd : 0;
    const usedPct = a.remaining_pct == null ? 0 : Math.max(0, 100 - a.remaining_pct);
    const credits = num(raw.credits_used_today) ?? 0;
    await db`INSERT INTO ai_fleet_daily_usage (account_id, usage_date, used_pct, spend_usd, credits_used, samples, updated_at)
      VALUES (${id}, ${today}, ${usedPct}, ${spend}, ${credits}, 1, now())
      ON CONFLICT (account_id, usage_date) DO UPDATE SET used_pct = GREATEST(ai_fleet_daily_usage.used_pct, EXCLUDED.used_pct),
        spend_usd = ai_fleet_daily_usage.spend_usd + EXCLUDED.spend_usd, credits_used = GREATEST(ai_fleet_daily_usage.credits_used, EXCLUDED.credits_used),
        samples = ai_fleet_daily_usage.samples + 1, updated_at = now()`;
    upserted++;
  }
  const syncId = num(b.completed_sync_id);
  if (syncId != null) await db`UPDATE ai_fleet_sync_requests SET status = 'completed', completed_at = now(), claimed_by = COALESCE(claimed_by, ${str(b.collector_machine)}) WHERE id = ${syncId}`;
  if (upserted) await db`UPDATE ai_fleet_sync_requests SET status = 'completed', completed_at = now() WHERE status IN ('pending','claimed')`;
  for (const u of Array.isArray(b.reauth_updates) ? b.reauth_updates.filter(isObj) : []) {
    const id = str(u.id);
    if (!id) continue;
    await db`UPDATE ai_fleet_reauth_sessions SET status = COALESCE(${str(u.status)}, status), verification_url = COALESCE(${str(u.verification_url)}, verification_url),
      user_code = COALESCE(${str(u.user_code)}, user_code), instructions = COALESCE(${str(u.instructions)}, instructions),
      collector_machine = COALESCE(${str(u.collector_machine)}, collector_machine), expires_at = COALESCE(${ts(u.expires_at)}::timestamptz, expires_at), updated_at = now()
      WHERE id = ${id}`;
  }
  const all = ((await db`SELECT * FROM ai_fleet_accounts`) as R[]).map(toAccount);
  const alerts = computeAlertTriggers(all);
  const states = new Map(((await db`SELECT * FROM ai_fleet_alert_state`) as R[]).map((s) => [String(s.alert_key), s]));
  let alerts_fired = 0;
  for (const al of alerts) {
    const st = states.get(al.key);
    const last = st ? Date.parse(String(new Date(st.last_alerted_at as string).toISOString())) : 0;
    if (st && st.last_status === al.status && Date.now() - last < ALERT_COOLDOWN_MS) continue;
    try { await sendApnsAlert({ title: al.title, body: al.body, data: { kind: "ai_fleet", account_id: al.account_id } }); } catch (e) { console.error("[ai-fleet apns]", e); }
    const ntfy = process.env.NTFY_URL;
    if (ntfy) { try { await fetch(ntfy, { method: "POST", headers: { Title: al.title }, body: al.body }); } catch (e) { console.error("[ai-fleet ntfy]", e); } }
    await db`INSERT INTO ai_fleet_alert_state (alert_key, last_status, last_alerted_at) VALUES (${al.key}, ${al.status}, now())
      ON CONFLICT (alert_key) DO UPDATE SET last_status = EXCLUDED.last_status, last_alerted_at = now()`;
    alerts_fired++;
  }
  return NextResponse.json({ ok: true, upserted, skipped, alerts_fired });
}
