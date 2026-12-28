export type Row = Record<string, any>;
export const n = (v: unknown, d = 2) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? "—" : Number(v).toFixed(d));
export const usd = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—"
  : `${Number(v) < 0 ? "-" : ""}$${Math.abs(Number(v)).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
export const pct = (v: unknown, d = 2, sign = true) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—"
  : `${sign && Number(v) > 0 ? "+" : ""}${Number(v).toFixed(d)}%`);
export const pnlCls = (v: unknown) => !Number.isFinite(Number(v)) || Number(v) === 0 ? "" : Number(v) > 0 ? "up" : "down";
const labels: Record<string,string> = { calm_range:"Calm/Range", trend_catalyst:"Trend/Catalyst", off_hours:"Off-Hours", pre_market:"Pre-Market", after_hours:"After-Hours", brokerage_manager:"Brokerage Manager" };
export function formatLabel(raw: unknown): string {
  if (raw == null || raw === "") return "—";
  return String(raw).replace(/\b[a-z\d]+(?:_[a-z\d]+)+\b/gi, key => labels[key.toLowerCase()] ?? key.split("_").map(word =>
    /^(orb|ema|rsi|vwap|macd|rvol|atr|vix|etf|oco|spy|qqq|dte|iv|ai|pnl|et|atm|0dte)$/i.test(word) ? word.toUpperCase() : word[0].toUpperCase()+word.slice(1).toLowerCase()).join(" "))
    .replace(/\b(?:15:15|15:20|3:15(?:\s*PM)?|3:20\s*PM)(?:\s*ET)?\b/gi, "3:20 PM ET");
}
export const metric = (value: unknown, digits=2, suffix="") => Number(value)>0 && Number.isFinite(Number(value)) ? n(value,digits)+suffix : "—";
export const confidenceText = (v:unknown) => v == null || v === "" || !(Number(v)>=0 && Number(v)<=100) ? "—" : pct(Number(v)*(Number(v)<=1?100:1),0,false);
export const tempC = (v: unknown) => (v === null || v === undefined || !Number.isFinite(Number(v)) ? "—" : `${Number(v).toFixed(1)}°C`);
export const ago = (d: unknown) => {
  if (!d) return "—";
  const ms = new Date(d as string).getTime();
  if (!Number.isFinite(ms)) return "—";
  const s = Math.max(0, Math.round((Date.now() - ms) / 1000));
  return s < 90 ? `${s}s ago` : s < 5400 ? `${Math.round(s / 60)}m ago` : s < 172800 ? `${Math.round(s / 3600)}h ago` : `${Math.round(s / 86400)}d ago`;
};
export const isVix = (r: Row) => String(r.symbol ?? "").toUpperCase() === "VIX" || /:vix$/i.test(String(r.id ?? r.strategy_id ?? ""));
