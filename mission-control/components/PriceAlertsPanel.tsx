"use client";
import { useCallback, useEffect, useState } from "react";
import { formatLabel,n } from "./format";
import { C, pillStyle } from "./ui";

export type PriceAlert = { id: string; symbol: string; target_price: number; direction: "above" | "below"; label: string | null; note: string | null;
  active: boolean; triggered_at: string | null; triggered_price: number | null; created_at: string };

/** Fetch / create / delete price alerts for one symbol. Polls every 30s. */
export function usePriceAlerts(symbol: string, enabled=true) {
  const [alerts, setAlerts] = useState<PriceAlert[]>([]);
  const [err, setErr] = useState<string | null>(null);
  const load = useCallback(async () => {
    try { const r = await fetch(`/api/price-alerts?symbol=${encodeURIComponent(symbol)}`, { cache: "no-store", credentials: "same-origin" }); const j = await r.json().catch(() => null);
      if (r.ok && Array.isArray(j?.alerts)) setAlerts(j.alerts); } catch { /* keep last */ }
  }, [symbol]);
  useEffect(() => { setAlerts([]); if(!enabled)return; void load(); const t = setInterval(load, 30000); return () => clearInterval(t); }, [load,enabled]);
  const create = async (target_price: number, direction: "above" | "below", label: string | null) => {
    setErr(null);
    try { const r = await fetch("/api/price-alerts", { method: "POST", credentials: "same-origin", headers: { "content-type": "application/json" }, body: JSON.stringify({ symbol, target_price, direction, label }) });
      const j = await r.json().catch(() => null); if (!r.ok || !j?.alert) { setErr(j?.error ?? `Alert failed (${r.status})`); return false; }
      setAlerts((a) => [j.alert, ...a.filter((x) => x.id !== j.alert.id)]); return true; } catch { setErr("Network error"); return false; }
  };
  const remove = async (id: string) => {
    const prev = alerts; setAlerts((a) => a.filter((x) => x.id !== id));
    try { const r = await fetch(`/api/price-alerts?id=${encodeURIComponent(id)}`, { method: "DELETE", credentials: "same-origin" }); if (!r.ok) { setAlerts(prev); setErr(`Delete failed (${r.status})`); } }
    catch { setAlerts(prev); setErr("Network error"); }
  };
  return { alerts, err, create, remove, reload: load };
}

export type QuickLevel = { key: string; label: string; price: number | null | undefined };

/** Quick-alert bar + active/triggered alert list. `pending` is a price picked by tapping the chart. */
export function PriceAlertsPanel({ symbol, current, levels, pending, onClearPending, api }:
  { symbol: string; current: number | null; levels: QuickLevel[]; pending: number | null; onClearPending: () => void; api: ReturnType<typeof usePriceAlerts> }) {
  const [price, setPrice] = useState("");
  const [label, setLabel] = useState<string | null>(null);
  const [dir, setDir] = useState<"auto" | "above" | "below">("auto");
  const [busy, setBusy] = useState(false);
  useEffect(()=>{setPrice("");setLabel(null);setDir("auto");setBusy(false)},[symbol]);
  useEffect(() => { if (pending != null) { setPrice(pending.toFixed(2)); setLabel("Chart tap"); setDir("auto"); } }, [pending]);
  const p = Number(price);
  const valid = price !== "" && Number.isFinite(p) && Math.round(p*100)>0;
  const autoDir: "above" | "below" = current != null && p < current ? "below" : "above";
  const eff = dir === "auto" ? autoDir : dir;
  const submit = async () => { if (!valid) return; setBusy(true); const ok = await api.create(Math.round(p * 100) / 100, eff, label ?? "Custom"); setBusy(false); if (ok) { setPrice(""); setLabel(null); setDir("auto"); onClearPending(); } };
  const active = api.alerts.filter((a) => a.active && !a.triggered_at);
  const fired = api.alerts.filter((a) => !a.active || a.triggered_at);
  return (
    <div style={{ marginTop: 8, display: "grid", gap: 8 }}>
      <div style={{ display: "flex", gap: 6, flexWrap: "wrap", alignItems: "center", fontSize: 12 }}>
        <span style={{ color: C.amber, fontWeight: 600 }}>🔔 Alert</span>
        {levels.filter((l) => Number(l.price)>0 && Number.isFinite(Number(l.price))).map((l) => (
          <button key={l.key} className={`pill ${label === l.label ? "on" : ""}`} onClick={() => { onClearPending(); setPrice(Number(l.price).toFixed(2)); setLabel(l.label); setDir("auto"); }}>{l.label} {n(l.price)}</button>))}
        <input aria-label="Alert price" inputMode="decimal" placeholder="Custom price" value={price} style={{ width: 96 }}
          onChange={(e) => { onClearPending();setPrice(e.target.value.replace(/[^0-9.]/g, "")); setLabel("Custom"); }} />
        <div className="seg compact" style={{ margin: 0 }}>{(["above", "below"] as const).map((d) => (
          <button key={d} className={(valid || dir !== 'auto') && eff === d ? "on" : ""} onClick={() => setDir(dir === d ? "auto" : d)} title={dir === "auto" ? "Auto-picked from current price" : "Manual override"}>{d === "above" ? "▲ Above" : "▼ Below"}</button>))}</div>
        <button disabled={!valid || busy} onClick={() => void submit()} style={{ borderColor: C.amber, color: C.amber }}>{busy ? "Saving…" : `Set ${symbol} alert`}</button>
        {valid && <span style={{ color: C.mute }}>{symbol} {eff} {n(p)}{dir === "auto" ? " (auto)" : ""}</span>}
      </div>
      <small style={{ color: C.mute }}>Tap the chart, then choose Add alert to use that price.</small>
      {api.err && <div className="down small" role="alert">{api.err}</div>}
      {(active.length > 0 || fired.length > 0) && (<div style={{ display: "grid", gap: 4 }}>
        {[...active, ...fired].map((a) => {
          const trig = !a.active || !!a.triggered_at;
          return (<div key={a.id} style={{ display: "flex", alignItems: "center", gap: 8, padding: "5px 8px", borderRadius: 8, background: C.bg, border: `1px solid ${C.line}`, fontSize: 12, opacity: trig ? 0.75 : 1 }}>
            <span style={pillStyle(trig ? C.up : C.amber)}>{trig ? "Triggered" : "Active"}</span>
            <b style={{ color: C.text, fontVariantNumeric: "tabular-nums" }}>{a.direction === "above" ? "▲" : "▼"} {n(a.target_price)}</b>
            <span style={{ color: C.dim, flex: 1, minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{a.label ? formatLabel(a.label):""}{a.note ? ` · ${a.note}` : ""}
              {trig && a.triggered_at ? ` · hit ${n(a.triggered_price)} at ${new Date(a.triggered_at).toLocaleTimeString("en-US", { timeZone: "America/New_York", hour: "numeric", minute: "2-digit" })} ET` : ""}</span>
            <button aria-label={`Delete alert ${n(a.target_price)}`} title="Delete" onClick={() => void api.remove(a.id)} style={{ padding: "0 8px" }}>✕</button></div>);
        })}</div>)}
    </div>
  );
}
