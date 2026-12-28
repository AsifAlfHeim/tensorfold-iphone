"use client";
import { RISK_PREF_NOTE } from "@/lib/round10";
import { useState } from "react";
import type { Control, RiskPref } from "@/lib/control";

const PREFS: [RiskPref, string][] = [["conservative", "Conservative"], ["standard", "Standard"], ["aggressive", "Aggressive"]];
const etTime = (iso: string | null) => (iso ? new Date(iso).toLocaleString("en-US", { timeZone: "America/New_York", hour: "numeric", minute: "2-digit", second: "2-digit" }) + " ET" : "—");

/** Daily Control Panel: pause entries, risk dial, note, reroll plan. Writes via POST /api/control (session cookie). */
export function DailyControlPanel({ initial }: { initial: Control | null }) {
  const [c, setC] = useState<Control | null>(initial);
  const [note, setNote] = useState(initial?.note ?? "");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  async function send(patch: Record<string, unknown>, ok?: string) {
    setBusy(true); setErr(null); setMsg(null);
    try {
      const res = await fetch("/api/control", { method: "POST", credentials: "same-origin", headers: { "content-type": "application/json" },
        body: JSON.stringify({ ...(c ? { date: c.trading_date } : {}), ...patch, updated_by: "dashboard" }) });
      const j = await res.json().catch(() => ({}));
      if (!res.ok) { setErr(j.error ?? `Request failed (${res.status})`); return; }
      setC(j.control); if (ok) setMsg(ok);
    } catch { setErr("Network error"); } finally { setBusy(false); }
  }

  const paused = c?.paused_new_entries ?? false, pref = c?.risk_preference ?? "standard";
  return (
    <section className="card" id="control"><h2>Daily Control Panel{c ? ` · ${c.trading_date}` : ""}</h2>
      {!c && <div className="banner">Control state unavailable. Changes will create today&apos;s record.</div>}
      <div className="ctl">
        <div className="ctl-row">
          <span><b>Pause New Entries Today · {paused?"Paused":"Enabled"}</b><small>0DTE positions still close flat by 3:20 PM ET; non-0DTE swings may hold past close</small></span>
          <button role="switch" aria-label="Pause new entries today" aria-checked={paused} className={`toggle ${paused ? "on" : ""}`} disabled={busy}
            onClick={() => void send({ paused_new_entries: !paused })}><i /></button>
        </div>
        <div className="ctl-row"><span><b>Daily Risk Preference</b><small>Sizing bias for today&apos;s plan</small></span>
          <small className="dim" data-testid="risk-pref-note">{RISK_PREF_NOTE}</small>
          <div className="dial" role="radiogroup" aria-label="Daily risk preference">{PREFS.map(([k, l]) => (
            <button key={k} role="radio" aria-checked={pref === k} className={`${k} ${pref === k ? "on" : ""}`} disabled={busy}
              onClick={() => pref !== k && void send({ risk_preference: k })}>{l}</button>))}</div>
        </div>
        <form className="ctl-row" onSubmit={(e) => { e.preventDefault(); void send({ note }, "Note saved"); }}>
          <input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Optional daily note for the Brokerage Manager" maxLength={2000} aria-label="Daily note" style={{ flex: 1 }} />
          <button type="submit" disabled={busy || note === (c?.note ?? "")}>Save</button>
        </form>
        <div className="ctl-row">
          <span><b>Reroll Today&apos;s Plan</b><small>Requested {etTime(c?.reroll_requested_at ?? null)}{c?.reroll_acknowledged_at ? ` · Acknowledged ${etTime(c.reroll_acknowledged_at)}` : ""}</small></span>
          <span className="chips" style={{ alignItems: "center" }}>
            {c?.reroll_pending && <span className="chip warn">Pending</span>}
            <button disabled={busy} onClick={() => void send({ reroll_plan: true }, "Reroll requested")}>Reroll Plan</button>
          </span>
        </div>
      </div>
      {msg && <div className="up small" role="status">{msg}</div>}
      {err && <div className="down small" role="alert">{err}</div>}
    </section>
  );
}
