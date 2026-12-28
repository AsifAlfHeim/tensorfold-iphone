"use client";
import { useEffect, useState } from "react";

export const THEMES = [
  { id: "oled", label: "OLED Pure Black", accent: "#64D2FF", bg: "#000000" },
  { id: "obsidian", label: "Obsidian Terminal", accent: "#38BDF8", bg: "#090D14" },
  { id: "emerald", label: "Midnight Emerald", accent: "#34D399", bg: "#040F0D" },
  { id: "amber", label: "Bloomberg Amber", accent: "#F59E0B", bg: "#0C0A07" },
  { id: "slate", label: "Slate Glass", accent: "#818CF8", bg: "#0F141D" },
] as const;
export type ThemeId = (typeof THEMES)[number]["id"];
export const THEME_KEY = "alena.theme";
export const isTheme = (v: unknown): v is ThemeId => THEMES.some((t) => t.id === v);
/** Inline pre-paint script so the saved theme applies before hydration (no flash). */
export const themeBootScript = `try{var t=localStorage.getItem("${THEME_KEY}");if(${JSON.stringify(THEMES.map((t) => t.id))}.indexOf(t)>=0)document.documentElement.dataset.theme=t}catch(e){}`;

export function ThemeSelector() {
  const [theme, setTheme] = useState<ThemeId>("oled");
  useEffect(() => { try { const t = localStorage.getItem(THEME_KEY); if (isTheme(t)) setTheme(t); } catch {} }, []);
  const pick = (t: ThemeId) => {
    setTheme(t); document.documentElement.dataset.theme = t;
    try { localStorage.setItem(THEME_KEY, t); } catch {}
  };
  return <div className="theme-sel" role="radiogroup" aria-label="Theme">
    {THEMES.map((t) => <button key={t.id} type="button" role="radio" aria-checked={theme === t.id} title={t.label} aria-label={t.label}
      className={theme === t.id ? "on" : ""} onClick={() => pick(t.id)} style={{ background: t.bg, color: t.accent }}><i style={{ background: t.accent }} /></button>)}
  </div>;
}
