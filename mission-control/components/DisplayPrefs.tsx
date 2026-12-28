"use client";
import { useEffect, useRef, useState } from "react";
import { applyDensity, DEFAULT_PREFS, moveSection, PREFS_EVENT, prefsCss, readPrefs, resetLayout, SECTIONS, toggleSection, writePrefs, type UiPrefs } from "@/lib/uiPrefs";
import { playChime } from "@/lib/tradeChimes";

/** Persisted UI prefs (alena.uiPrefs.v1), synced across components and tabs. Applies density to <html data-density>. */
export function useUiPrefs(): [UiPrefs, (p: UiPrefs) => void] {
  const [prefs, setPrefs] = useState<UiPrefs>(DEFAULT_PREFS);
  useEffect(() => {
    setPrefs(readPrefs());
    const h = (e: Event) => setPrefs((e as CustomEvent<UiPrefs>).detail);
    const st = (e: StorageEvent) => { if (e.key?.startsWith("alena.uiPrefs")) setPrefs(readPrefs()); };
    window.addEventListener(PREFS_EVENT, h); window.addEventListener("storage", st);
    return () => { window.removeEventListener(PREFS_EVENT, h); window.removeEventListener("storage", st); };
  }, []);
  useEffect(() => applyDensity(prefs.density), [prefs.density]);
  return [prefs, (p) => { setPrefs(p); writePrefs(p); }];
}
/** Injects section order/visibility CSS for `[data-section]` wrappers. */
export function SectionLayoutStyle({ prefs }: { prefs: UiPrefs }) {
  return <style>{prefsCss(prefs)}</style>;
}

export function DisplayPrefs() {
  const [prefs, save] = useUiPrefs();
  const dlg = useRef<HTMLDialogElement>(null);
  const spaces = [...new Set(SECTIONS.map((s) => s.space))];
  return <>
    <button type="button" className="hdr-btn" aria-label="Display preferences" title="Display preferences" onClick={() => dlg.current?.showModal()}>Display</button>
    <dialog className="playbook prefs" ref={dlg} aria-label="Display preferences" onClick={(e) => { if (e.target === dlg.current) dlg.current?.close(); }}>
      <div className="guide-body">
        <div className="row"><h2>Display</h2><button type="button" onClick={() => dlg.current?.close()}>Done</button></div>
        <h3>Density</h3>
        <div className="seg">{(["compact", "spacious"] as const).map((d) => <button key={d} type="button" className={prefs.density === d ? "on" : ""} aria-pressed={prefs.density === d} onClick={() => save({ ...prefs, density: d })}>{d === "compact" ? "Compact" : "Spacious"}</button>)}</div>
        <h3>Trade chimes</h3>
        <div className="row"><label className="small"><input type="checkbox" checked={prefs.chimes} onChange={(e) => save({ ...prefs, chimes: e.target.checked })} /> Trade Chimes on open / trim / close</label>
          <button type="button" onClick={() => playChime("open")}>Test Chime</button></div>
        <div className="row"><h3>Sections</h3><button type="button" onClick={() => save(resetLayout(prefs))}>Reset</button></div>
        {spaces.map((sp) => <div key={sp}><small className="dim">{sp}</small>
          <ul className="prefs-list">{prefs.order.map((id) => SECTIONS.find((s) => s.id === id)!).filter((s) => s.space === sp).map((s, i, arr) =>
            <li key={s.id} className={prefs.hidden.includes(s.id) ? "off" : ""}>
              <label><input type="checkbox" checked={!prefs.hidden.includes(s.id)} onChange={() => save(toggleSection(prefs, s.id))} /> {s.label}</label>
              <span className="btns"><button type="button" aria-label={`Move ${s.label} up`} disabled={i === 0} onClick={() => save(moveSection(prefs, s.id, -1))}>↑</button>
                <button type="button" aria-label={`Move ${s.label} down`} disabled={i === arr.length - 1} onClick={() => save(moveSection(prefs, s.id, 1))}>↓</button></span>
            </li>)}</ul></div>)}
      </div>
    </dialog>
  </>;
}
