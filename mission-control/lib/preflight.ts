import { etClock, flatSecs, isTradingDay, OPEN_SECS } from "./marketCalendar";

export type CheckStatus = "pass" | "warn" | "fail";
export type PreflightCheck = { id: "risk" | "daily_loss" | "session" | "liquidity" | "pdt"; label: string; status: CheckStatus; reason: string };
export type PreflightResult = { status: CheckStatus; passed: number; checks: PreflightCheck[] };
type Row = Record<string, any>;
const num = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
const fx = (v: number) => `$${v.toFixed(2)}`;
export const PDT_EQUITY = 25000;

/** 5-point guardrail pre-flight for a trade, proposal, or open position. Missing data → warn, never a silent pass. */
export function preflight(item: Row, account: Row | null | undefined, now = new Date()): PreflightResult {
  const eq = num(account?.total_equity);
  const riskPct = num(account?.max_risk_per_trade_pct) ?? 25;
  const capPct = num(account?.daily_loss_cap_pct) ?? 24;
  const checks: PreflightCheck[] = [];
  // 1. Risk / sizing
  const qty = Math.abs(num(item.qty) ?? 1), mult = /option|call|put|spread|vertical/i.test(String(item.instrument_type ?? item.strategy_name ?? item.type ?? "")) ? 100 : 1;
  const risk = num(item.max_loss) ?? num(item.risk_usd) ?? (num(item.entry_price) != null && num(item.stop) != null ? Math.abs(num(item.entry_price)! - num(item.stop)!) * qty * mult : num(item.cost_basis) ?? (num(item.entry_price) != null ? num(item.entry_price)! * qty * mult : null));
  if (eq == null || risk == null) checks.push({ id: "risk", label: "Risk / Sizing Cap", status: "warn", reason: "Risk or equity unknown" });
  else { const p = (Math.abs(risk) / eq) * 100; checks.push({ id: "risk", label: "Risk / Sizing Cap", status: p > riskPct ? "fail" : p > riskPct * 0.8 ? "warn" : "pass", reason: `${fx(Math.abs(risk))} = ${p.toFixed(1)}% of equity (cap ${riskPct}%)` }); }
  // 2. Daily loss limit
  const day = (num(account?.day_realized_pnl) ?? 0) + (num(account?.day_unrealized_pnl) ?? 0);
  if (eq == null) checks.push({ id: "daily_loss", label: "Daily Loss Limit", status: "warn", reason: "Account not synced" });
  else { const capUsd = ((eq - day) * capPct) / 100, used = day < 0 ? (-day / capUsd) * 100 : 0;
    checks.push({ id: "daily_loss", label: "Daily Loss Limit", status: used >= 100 ? "fail" : used >= 70 ? "warn" : "pass", reason: `${used.toFixed(0)}% of ${fx(capUsd)} daily cap used` }); }
  // 3. Session window
  const { date, secs } = etClock(now), flat = flatSecs(date);
  if (!isTradingDay(date) || secs < OPEN_SECS) checks.push({ id: "session", label: "Session Window", status: "warn", reason: "Market closed · no live entries" });
  else if (secs >= flat) checks.push({ id: "session", label: "Session Window", status: "fail", reason: "Past 3:20 PM closeout · be flat" });
  else if (flat - secs <= 15 * 60) checks.push({ id: "session", label: "Session Window", status: "warn", reason: `${Math.ceil((flat - secs) / 60)}m to 3:20 PM closeout` });
  else checks.push({ id: "session", label: "Session Window", status: "pass", reason: "Inside trading window" });
  // 4. Spread / liquidity
  const bid = num(item.bid), ask = num(item.ask);
  if (bid == null || ask == null || ask <= 0) checks.push({ id: "liquidity", label: "Spread / Liquidity", status: "warn", reason: "No live bid/ask" });
  else { const mid = (bid + ask) / 2, sp = mid > 0 ? ((ask - bid) / mid) * 100 : 100;
    checks.push({ id: "liquidity", label: "Spread / Liquidity", status: sp > 15 ? "fail" : sp > 7 ? "warn" : "pass", reason: `Spread ${sp.toFixed(1)}% of mid` }); }
  // 5. PDT / buying power
  const bp = num(account?.buying_power), trades = num(account?.daily_trades_count) ?? 0, limit = num(account?.daily_trades_limit) ?? 2;
  if (bp == null || eq == null) checks.push({ id: "pdt", label: "PDT / Buying Power", status: "warn", reason: "Buying power unknown" });
  else if (risk != null && Math.abs(risk) > bp) checks.push({ id: "pdt", label: "PDT / Buying Power", status: "fail", reason: `Needs ${fx(Math.abs(risk))}, ${fx(bp)} available` });
  else if (eq < PDT_EQUITY && trades >= limit) checks.push({ id: "pdt", label: "PDT / Buying Power", status: "fail", reason: `${trades}/${limit} trades used · PDT guard` });
  else checks.push({ id: "pdt", label: "PDT / Buying Power", status: eq < PDT_EQUITY && trades === limit - 1 ? "warn" : "pass", reason: `${fx(bp)} BP · ${trades}/${limit} trades` });
  const status: CheckStatus = checks.some((c) => c.status === "fail") ? "fail" : checks.some((c) => c.status === "warn") ? "warn" : "pass";
  return { status, passed: checks.filter((c) => c.status === "pass").length, checks };
}
