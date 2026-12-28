"use client";
import { useCallback, useEffect, useState } from "react";
import {
  DEEPSEEK_LOW_BALANCE_USD, PRIMARY_LANE_LOW_PCT, formatRelativeSync, formatResetCountdown,
  type AiAccountStatus, type AiFleetAccount, type AiFleetResponse, type AiReauthSession,
} from "@/lib/aiFleet";

const LABELS: Record<AiAccountStatus, string> = { ok: "OK", low: "Low", needs_reauth: "Re-auth needed", stale: "Stale", unknown: "Unknown" };
const money = (v: number | null | undefined) => (v == null ? "—" : `${v < 0 ? "-" : ""}$${Math.abs(v).toFixed(2)}`);

function Sparkline({ a }: { a: AiFleetAccount }) {
  const pts = a.sparkline ?? [];
  const vals = pts.map((p) => (a.billing_mode === "flat" ? p.used_pct : p.spend_usd || p.used_pct));
  const max = Math.max(1, ...vals);
  return (
    <div className="ai-spark" aria-label="7-day usage">
      {pts.map((p, i) => <span key={p.date} title={`${p.date}: ${vals[i].toFixed(1)}`} style={{ height: `${Math.max(6, (vals[i] / max) * 100)}%` }} />)}
    </div>
  );
}

function ReauthCard({ s, onClose }: { s: AiReauthSession; onClose: () => void }) {
  const [copied, setCopied] = useState(false);
  const copy = () => { if (s.user_code) void navigator.clipboard?.writeText(s.user_code).then(() => { setCopied(true); setTimeout(() => setCopied(false), 1500); }); };
  return (
    <div className="ai-reauth" role="dialog" aria-label="Mobile re-auth">
      <div className="row"><b>Mobile Re-Auth · {s.account_id}</b><span className={`tag ai-${s.status}`}>{s.status.replace(/_/g, " ")}</span>
        <button type="button" className="hdr-btn" aria-label="Close" onClick={onClose}>×</button></div>
      {s.verification_url && <a href={s.verification_url} target="_blank" rel="noopener noreferrer" className="hdr-btn">Open verification link ↗</a>}
      {s.user_code && <div className="row"><code className="ai-code">{s.user_code}</code><button type="button" className="hdr-btn" onClick={copy}>{copied ? "Copied" : "Copy"}</button></div>}
      {s.instructions && <small>{s.instructions}</small>}
      {s.status === "pending" && !s.user_code && <small className="dim">Waiting for Studio collector to issue a code…</small>}
    </div>
  );
}

export function AiFleetPanel({ focusAccount }: { focusAccount?: string | null }) {
  const [data, setData] = useState<AiFleetResponse | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [cooldown, setCooldown] = useState(0);
  const [session, setSession] = useState<AiReauthSession | null>(null);
  const load = useCallback(() => fetch("/api/ai-fleet", { cache: "no-store" }).then((r) => (r.ok ? r.json() : Promise.reject(new Error(`HTTP ${r.status}`))))
    .then((j: AiFleetResponse) => {
      setData(j); setErr(null); setCooldown(j.sync.cooldown_remaining_sec);
      setSession((s) => (s ? j.accounts.find((a) => a.account_id === s.account_id)?.reauth ?? s : s));
    }).catch((e: Error) => setErr(e.message)), []);
  const fast = !!data?.sync.pending || (session?.status === "pending");
  useEffect(() => {
    void load();
    const id = setInterval(() => { if (!document.hidden) void load(); }, fast ? 4000 : 30000);
    return () => clearInterval(id);
  }, [load, fast]);
  useEffect(() => {
    if (cooldown <= 0) return;
    const id = setTimeout(() => setCooldown((c) => Math.max(0, c - 1)), 1000);
    return () => clearTimeout(id);
  }, [cooldown]);
  useEffect(() => { if (focusAccount) document.getElementById(`ai-${focusAccount}`)?.scrollIntoView({ block: "center" }); }, [focusAccount, data]);
  const sync = async () => {
    const r = await fetch("/api/ai-fleet/sync", { method: "POST" });
    const j = await r.json().catch(() => ({}));
    setCooldown(Number(j.cooldown_remaining_sec) || 0);
    void load();
  };
  const reauth = async (id: string) => {
    const r = await fetch("/api/ai-fleet/reauth", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ account_id: id }) });
    const j = await r.json().catch(() => null);
    if (j?.session) setSession(j.session as AiReauthSession);
  };
  const sp = data?.spend;
  return (
    <div className="ai-fleet" data-testid="ai-fleet-panel">
      <div className={`ai-best ${data?.best_lane ? "" : "warn"}`}>
        <small>Best Available Lane</small>
        <b>{data?.best_lane ? data.best_lane.display_name : data ? "No healthy lane" : "Loading…"}</b>
        {data?.best_lane && <small>{data.best_lane.reason}</small>}
      </div>
      <div className="ai-spend" aria-label="AI Spend vs. Trading P&L · 30d">
        <small className="dim" style={{ gridColumn: "1/-1" }}>Reporting period · 30d (shared)</small>
        <div><small>AI Spend · Paid API · 30d</small><b>{money(sp?.paid_api_month_usd)}</b></div>
        <div><small>AI Spend · Flat subs · 30d</small><b>{money(sp?.flat_subs_month_usd)}</b></div>
        <div><small>Trading P&amp;L · 30d</small><b className={(sp?.trading_pnl_month_usd ?? 0) < 0 ? "down" : "up"}>{money(sp?.trading_pnl_month_usd)}</b></div>
        <div><small>Net After AI · 30d</small><b>{money(sp?.trading_pnl_month_usd == null ? null : Number(sp.trading_pnl_month_usd) - Number(sp?.paid_api_month_usd ?? 0) - Number(sp?.flat_subs_month_usd ?? 0))}</b></div>
        <div><small>DeepSeek Balance</small><b>{money(sp?.deepseek_balance_usd)}</b></div>
      </div>
      <div className="row ai-toolbar">
        <button type="button" className="hdr-btn" disabled={cooldown > 0} onClick={sync} title="Metadata only — no prompts or content are collected">
          {cooldown > 0 ? `Cooldown ${cooldown}s` : data?.sync.pending ? "Sync queued…" : "Sync Now"}</button>
        <small className="dim">Metadata-only sync{data?.sync.last_requested_at ? ` · requested ${formatRelativeSync(data.sync.last_requested_at, new Date())}` : ""}</small>
        {err && <small className="down">{err}</small>}
      </div>
      {session && <ReauthCard s={session} onClose={() => setSession(null)} />}
      <div className="ai-grid">
        {(data?.accounts ?? []).map((a) => {
          const st = a.effective_status ?? a.status, now = new Date();
          return (
            <div className={`m ai-card ai-${st} ${focusAccount === a.account_id ? "focus" : ""}`} id={`ai-${a.account_id}`} key={a.account_id}>
              <div className="row"><b>{a.display_name}</b><span className={`tag ai-${st}`}>{LABELS[st]}</span></div>
              <small className="dim">{a.provider}{a.models.length ? ` · ${a.models.join(", ")}` : ""}</small>
              {a.remaining_pct != null ? (
                <div className="ai-bar" aria-label={`${Math.round(a.remaining_pct)}% remaining`}><span style={{ width: `${Math.max(0, Math.min(100, a.remaining_pct))}%` }} /><em>{Math.round(a.remaining_pct)}% left</em></div>
              ) : a.balance_usd != null ? <b>{money(a.balance_usd)} balance</b>
                : a.credits_remaining != null ? <b>{a.credits_remaining.toLocaleString()} credits</b> : <span className="dim">No quota data</span>}
              <small>{formatResetCountdown(a.resets_at, now)}{a.primary_window ? ` · ${a.primary_window}` : ""}</small>
              <Sparkline a={a} />
              <div className="row"><small className="dim">Last synced {formatRelativeSync(a.last_synced_at, now)}</small>
                <button type="button" className="hdr-btn" onClick={() => reauth(a.account_id)}>Re-auth on iPhone</button></div>
              {a.detail && <small className="dim">{a.detail}</small>}
            </div>
          );
        })}
        {data && !data.accounts.length && <span className="dim">No AI accounts reported yet. Studio collector will populate this.</span>}
      </div>
      <small className="dim ai-foot">Alerts (APNs/ntfy): DeepSeek &lt; ${DEEPSEEK_LOW_BALANCE_USD} · Primary AI lane &lt; {PRIMARY_LANE_LOW_PCT}% · Re-auth needed. 6h cooldown per alert.</small>
    </div>
  );
}
