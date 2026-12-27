/** Shared inline-style tokens (zinc dark theme, emerald / rose / amber accents). */
export const C = { bg: "#09090b", card: "#18181b", line: "#27272a", dim: "#a1a1aa", mute: "#71717a", text: "#f4f4f5",
  up: "#34d399", down: "#fb7185", amber: "#fbbf24" };
export const tint = (hex: string, a: number) => {
  const h = hex.replace("#", ""); const v = parseInt(h, 16);
  return `rgba(${(v >> 16) & 255},${(v >> 8) & 255},${v & 255},${a})`;
};
export const pillStyle = (color: string, solid = false): React.CSSProperties => ({ display: "inline-flex", alignItems: "center", gap: 4,
  padding: "1px 7px", borderRadius: 999, fontSize: 11, fontWeight: 600, whiteSpace: "nowrap",
  color: solid ? "#052e16" : color, background: solid ? color : tint(color, 0.14), border: `1px solid ${tint(color, 0.35)}` });
