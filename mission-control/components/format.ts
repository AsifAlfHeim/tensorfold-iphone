export type Row = Record<string, any>;
export const n = (v: unknown, d = 2) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? "—" : Number(v).toFixed(d));
export const usd = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—"
  : `${Number(v) < 0 ? "-" : ""}$${Math.abs(Number(v)).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
export const pct = (v: unknown, d = 2, sign = true) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—"
  : `${sign && Number(v) > 0 ? "+" : ""}${Number(v).toFixed(d)}%`);
export const pnlCls = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "" : Number(v) >= 0 ? "up" : "down");
export const tempC = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—" : `${Number(v).toFixed(1)}°C`);
export const ago = (d: unknown) => {
  if (!d) return "—";
  const ms = new Date(d as string).getTime();
  if (!Number.isFinite(ms)) return "—";
  const s = Math.max(0, Math.round((Date.now() - ms) / 1000));
  return s < 90 ? `${s}s ago` : s < 5400 ? `${Math.round(s / 60)}m ago` : s < 172800 ? `${Math.round(s / 3600)}h ago` : `${Math.round(s / 86400)}d ago`;
};
export const isVix = (r: Row) => String(r.symbol ?? "").toUpperCase() === "VIX" || /:vix$/i.test(String(r.id ?? r.strategy_id ?? ""));
