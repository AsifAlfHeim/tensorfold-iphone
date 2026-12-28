"use client";
import { useCallback, useEffect, useRef, useState } from "react";
import { hardCloseCountdown } from "@/lib/round7";
import { MarketChart } from "./MarketChart";
import { FlashValue, SessionPill, useSession } from "./LiveBits";
import { n, pnlCls, usd, type Row } from "./format";

type WakeLock = { release: () => Promise<void> };
/** Requests a screen wake lock while `active`; re-acquires on tab return; releases on cleanup. No-op when unsupported. */
export function useWakeLock(active: boolean) {
  const [held, setHeld] = useState(false);
  useEffect(() => {
    if (!active) return;
    const nav = navigator as Navigator & { wakeLock?: { request: (t: "screen") => Promise<WakeLock> } };
    let lock: WakeLock | null = null, done = false;
    const get = async () => {
      try { if (!nav.wakeLock || document.hidden) return; const l = await nav.wakeLock.request("screen"); if (done) { void l.release().catch(() => {}); return; } lock = l; setHeld(true); }
      catch { setHeld(false); }
    };
    const vis = () => { if (!document.hidden && !lock) void get(); };
    void get(); document.addEventListener("visibilitychange", vis);
    return () => { done = true; document.removeEventListener("visibilitychange", vis); void lock?.release().catch(() => {}); lock = null; setHeld(false); };
  }, [active]);
  return held;
}

/** Always-on desk-stand overlay: big live chart, tick-flashing price, session freshness, P&L and the 3:20 PM ET countdown. */
export function AmbientMode({ open, onClose, symbols, account, initial = "SPY" }: { open: boolean; onClose: () => void; symbols: string[]; account: Row | null; initial?: string }) {
  const [sym, setSym] = useState(initial);
  const [bar, setBar] = useState<{ close: number; ts: string } | null>(null);
  const [now, setNow] = useState<Date | null>(null);
  const session = useSession();
  const wake = useWakeLock(open);
  const root = useRef<HTMLDivElement>(null);
  useEffect(() => { if (open) setSym((s) => s || initial); }, [open, initial]);
  useEffect(() => { if (!open) return; const t = () => setNow(new Date()); t(); const id = setInterval(t, 1000);
    const key = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    window.addEventListener("keydown", key); root.current?.focus();
    return () => { clearInterval(id); window.removeEventListener("keydown", key); }; }, [open, onClose]);
  const onLatest = useCallback((b: { close: number; ts: string } | null) => setBar(b ? { close: b.close, ts: b.ts } : null), []);
  useEffect(() => setBar(null), [sym]);
  if (!open) return null;
  const cd = now ? hardCloseCountdown(now) : null;
  const openPnl = account?.day_unrealized_pnl ?? null, dayPnl = account ? Number(account.day_realized_pnl ?? 0) + Number(account.day_unrealized_pnl ?? 0) : null;
  const list = [...new Set([sym, ...symbols])];
  return <div className="ambient" role="dialog" aria-modal="true" aria-label="Ambient desk mode" ref={root} tabIndex={-1}>
    <div className="ambient-drift">
      <div className="ambient-top">
        <select aria-label="Ambient symbol" value={sym} onChange={(e) => setSym(e.target.value)}>{list.map((s) => <option key={s} value={s}>{s}</option>)}</select>
        <SessionPill lastTickAt={bar?.ts ?? null} />
        <span className="brand-sp" />
        <span className="dim small">{wake ? "Screen awake" : ""}</span>
        <button type="button" onClick={onClose} aria-label="Close ambient mode">Close</button>
      </div>
      <div className="ambient-hero">
        <div><small className="dim">{sym}</small><b className="ambient-px"><FlashValue value={bar?.close ?? null} closed={session === "closed" || session == null} text={bar ? n(bar.close) : "—"} /></b></div>
        <div><small className="dim">Open P&amp;L</small><b className={pnlCls(openPnl)}>{usd(openPnl)}</b></div>
        <div><small className="dim">Day P&amp;L</small><b className={pnlCls(dayPnl)}>{usd(dayPnl)}</b></div>
        <div><small className="dim">Hard flat · {cd?.cutoff ?? "3:20 PM ET"}</small><b className={cd?.phase === "flatten" ? "down" : ""}>{cd?.text ?? "—"}</b><small className="dim">{cd?.etTime ?? ""}</small></div>
      </div>
      <MarketChart key={sym} symbol={sym} onLatest={onLatest} />
    </div>
  </div>;
}
