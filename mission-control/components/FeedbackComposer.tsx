"use client";
import { useCallback, useEffect, useState } from "react";
import type { TargetType, TradeFeedback } from "@/lib/feedback";
import { ago } from "./format";
import { C, pillStyle } from "./ui";

const REACTIONS = [["loved_entry", "Loved entry"], ["stop_too_tight", "Stop too tight"], ["great_trim", "Great trim"], ["chased", "Chased"], ["custom", "Custom"]] as const;
type Reaction = (typeof REACTIONS)[number][0];
const RLABEL: Record<string, string> = Object.fromEntries(REACTIONS);
const RCOL: Record<string, string> = { loved_entry: C.up, great_trim: "#22d3ee", stop_too_tight: C.amber, chased: C.down, custom: C.dim };

/** "+ Note" quick feedback on a trade, decision or brief. Persists to /api/feedback. */
export function FeedbackComposer({ targetType, targetId, symbol }: { targetType: TargetType; targetId: string; symbol?: string | null }) {
  const [open, setOpen] = useState(false);
  const [items, setItems] = useState<TradeFeedback[]>([]);
  const [reaction, setReaction] = useState<Reaction | null>(null);
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const load = useCallback(async () => {
    try {
      const r = await fetch(`/api/feedback?target_type=${targetType}&target_id=${encodeURIComponent(targetId)}`, { cache: "no-store", credentials: "same-origin" });
      const j = r.ok ? await r.json() : null;
      if (Array.isArray(j?.feedback)) setItems(j.feedback);
    } catch { /* offline: keep */ }
  }, [targetType, targetId]);
  useEffect(() => { void load(); }, [load]);

  async function save(e: React.FormEvent) {
    e.preventDefault();
    const text = note.trim() || (reaction && reaction !== "custom" ? RLABEL[reaction] : "");
    if (!text) { setErr("Add a note or pick a reaction"); return; }
    setBusy(true); setErr(null);
    try {
      const r = await fetch("/api/feedback", { method: "POST", headers: { "content-type": "application/json" }, credentials: "same-origin",
        body: JSON.stringify({ target_type: targetType, target_id: targetId, symbol: symbol ?? undefined, reaction: reaction ?? undefined, note: text }) });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.ok) { setErr(j.error ?? `Save failed (${r.status})`); return; }
      setItems((xs) => [j.item as TradeFeedback, ...xs]); setNote(""); setReaction(null); setOpen(false);
    } catch { setErr("Network error"); } finally { setBusy(false); }
  }

  return (
    <div style={{ display: "grid", gap: 6, marginTop: 6 }}>
      {items.length > 0 && <div style={{ display: "grid", gap: 4 }}>{items.map((f) => (
        <div key={f.id} style={{ display: "flex", gap: 6, alignItems: "baseline", fontSize: 12, flexWrap: "wrap" }}>
          {f.reaction && <span style={pillStyle(RCOL[f.reaction] ?? C.dim)}>{RLABEL[f.reaction] ?? f.reaction}</span>}
          <span style={{ color: C.text }}>{f.note}</span><span style={{ color: C.mute, fontSize: 10 }}>{ago(f.created_at)}{f.unread ? " · unread by Alena" : ""}</span></div>))}</div>}
      {!open ? <div><button type="button" className="pill" onClick={() => setOpen(true)} aria-label="Add feedback note">+ Note</button></div> : (
        <form onSubmit={save} style={{ display: "grid", gap: 6 }}>
          <div className="pills" style={{ margin: 0 }}>{REACTIONS.map(([k, l]) => (
            <button type="button" key={k} className={`pill ${reaction === k ? "on" : ""}`} aria-pressed={reaction === k} onClick={() => setReaction(reaction === k ? null : k)}
              style={reaction === k ? { borderColor: RCOL[k], color: RCOL[k] } : undefined}>{l}</button>))}</div>
          <div style={{ display: "flex", gap: 6 }}>
            <input value={note} onChange={(e) => setNote(e.target.value)} placeholder={reaction === "custom" || !reaction ? "Quick note for Alena…" : `${RLABEL[reaction]} (optional detail)`} maxLength={500} style={{ flex: 1, minWidth: 0 }} aria-label="Feedback note" autoFocus />
            <button type="submit" disabled={busy}>{busy ? "Saving…" : "Save"}</button>
            <button type="button" onClick={() => { setOpen(false); setErr(null); }} aria-label="Cancel">✕</button></div>
          {err && <span className="down small" role="alert">{err}</span>}
        </form>)}
    </div>
  );
}
