import { etClock, flatSecs, isTradingDay, OPEN_SECS } from "./marketCalendar";

export type CheckStatus = "pass" | "warn" | "fail";
export type PreflightCheck = { id: "risk" | "daily_loss" | "session" | "liquidity" | "pdt"; label: string; status: CheckStatus; reason: string };
export type PreflightResult = { status: CheckStatus; passed: number; checks: PreflightCheck[] };
type Row = Record<string, any>;
const num = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
const fx = (v: number) => `$${v.toFixed(2)}`;
export const PDT_EQUITY = 25000;
/** Dec 28 standing rule: strict 25% daily equity loss cap (realized + unrealized vs day-start equity). */
export const DAILY_LOSS_CAP_PCT = 25;

/** True when the item is a 0DTE contract (expires today). An option with unknown expiry is treated as 0DTE for the closeout check. */
export function isZeroDte(item: Row, now = new Date()): boolean {
  const dte = num(item.dte);
  if (dte !== null) return dte <= 0;
  const exp = item.expiry ?? item.expiration ?? item.expiration_date ?? (Array.isArray(item.legs) ? item.legs[0]?.expiry : null);
  if (typeof exp === "string" && /^\d{4}-\d{2}-\d{2}/.test(exp)) return exp.slice(0, 10) <= etClock(now).date;
  return /option|call|put|spread|vertical/i.test(String(item.instrument_type ?? item.strategy_name ?? item.type ?? "")) || (Array.isArray(item.legs) && item.legs.length > 0);
}

/** 5-point guardrail pre-flight for a trade, proposal, or open position. Missing data → warn, never a silent pass.
 *  Dec 28 rules: no per-trade cap and no daily trade-count cap; 25% daily equity loss cap; 0DTE flat by 3:20 PM ET (non-0DTE swings may hold past close). */
export function preflight(item: Row, account: Row | null | undefined, now = new Date()): PreflightResult {
  const eq = num(account?.total_equity);
  const cfgCap = num(account?.daily_loss_cap_pct);
  const capPct = cfgCap === null || cfgCap < 0 || cfgCap === 24 ? DAILY_LOSS_CAP_PCT : Math.min(cfgCap, DAILY_LOSS_CAP_PCT);
  const checks: PreflightCheck[] = [];
  // 1. Sizing vs buying power (no per-trade cap)
  const qty = Math.abs(num(item.qty) ?? 1), mult = /option|call|put|spread|vertical/i.test(String(item.instrument_type ?? item.strategy_name ?? item.type ?? "")) ? 100 : 1;
  const risk = num(item.max_loss) ?? num(item.risk_usd) ?? (num(item.entry_price) != null && num(item.stop) != null ? Math.abs(num(item.entry_price)! - num(item.stop)!) * qty * mult : num(item.cost_basis) ?? (num(item.entry_price) != null ? num(item.entry_price)! * qty * mult : null));
  const bp = num(account?.buying_power);
  if (bp == null || risk == null) checks.push({ id: "risk", label: "Sizing / Buying Power", status: "warn", reason: "Risk or buying power unknown · no per-trade cap" });
  else checks.push({ id: "risk", label: "Sizing / Buying Power", status: Math.abs(risk) > bp ? "fail" : "pass", reason: `${fx(Math.abs(risk))} risk · ${fx(bp)} buying power · no per-trade cap` });
  // 2. Daily loss limit (25% of day-start equity)
  const day = (num(account?.day_realized_pnl) ?? 0) + (num(account?.day_unrealized_pnl) ?? 0);
  if (eq == null) checks.push({ id: "daily_loss", label: "Daily Loss Limit", status: "warn", reason: "Account not synced" });
  else { const capUsd = ((eq - day) * capPct) / 100, used = day < 0 && capUsd > 0 ? (-day / capUsd) * 100 : 0;
    checks.push({ id: "daily_loss", label: "Daily Loss Limit", status: used >= 100 ? "fail" : used >= 70 ? "warn" : "pass", reason: `${used.toFixed(0)}% of ${fx(capUsd)} daily cap used (${capPct}% of day-start equity)` }); }
  // 3. Session window: 0DTE flat by 3:20 PM ET; non-0DTE swings may hold past close.
  const { date, secs } = etClock(now), flat = flatSecs(date), zero = isZeroDte(item, now);
  if (!isTradingDay(date) || secs < OPEN_SECS) checks.push({ id: "session", label: "Session Window", status: "warn", reason: "Market closed · no live entries" });
  else if (secs >= flat) checks.push(zero
    ? { id: "session", label: "Session Window", status: "fail", reason: "Past 3:20 PM · 0DTE must be flat" }
    : { id: "session", label: "Session Window", status: "pass", reason: "Past 3:20 PM · non-0DTE swing may hold past close" });
  else if (flat - secs <= 15 * 60) checks.push({ id: "session", label: "Session Window", status: zero ? "warn" : "pass", reason: zero ? `${Math.ceil((flat - secs) / 60)}m to 3:20 PM · 0DTE flat by 3:20 PM ET` : "Non-0DTE swing may hold past close" });
  else checks.push({ id: "session", label: "Session Window", status: "pass", reason: "Inside trading window" });
  // 4. Spread / liquidity
  const bid = num(item.bid), ask = num(item.ask);
  if (bid == null || ask == null || ask <= 0) checks.push({ id: "liquidity", label: "Spread / Liquidity", status: "warn", reason: "No live bid/ask" });
  else { const mid = (bid + ask) / 2, sp = mid > 0 ? ((ask - bid) / mid) * 100 : 100;
    checks.push({ id: "liquidity", label: "Spread / Liquidity", status: sp > 15 ? "fail" : sp > 7 ? "warn" : "pass", reason: `Spread ${sp.toFixed(1)}% of mid` }); }
  // 5. Buying power (no daily trade-count cap)
  const trades = num(account?.daily_trades_count) ?? 0;
  if (bp == null || eq == null) checks.push({ id: "pdt", label: "Buying Power", status: "warn", reason: "Buying power unknown" });
  else if (risk != null && Math.abs(risk) > bp) checks.push({ id: "pdt", label: "Buying Power", status: "fail", reason: `Needs ${fx(Math.abs(risk))}, ${fx(bp)} available` });
  else checks.push({ id: "pdt", label: "Buying Power", status: "pass", reason: `${fx(bp)} BP available · ${trades} trade${trades === 1 ? "" : "s"} today · no daily cap` });
  const status: CheckStatus = checks.some((c) => c.status === "fail") ? "fail" : checks.some((c) => c.status === "warn") ? "warn" : "pass";
  return { status, passed: checks.filter((c) => c.status === "pass").length, checks };
}
