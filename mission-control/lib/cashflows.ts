import { sql } from "./db";

export type FlowType = "deposit" | "withdrawal";
export type Cashflow = { id: number | null; occurred_at: string; amount: number; flow_type: FlowType; note: string; created_at: string };
export type CashflowSummary = { net_cashflow_usd: number; total_deposits_usd: number; total_withdrawals_usd: number; count: number };
type Row = Record<string, any>;
const r2 = (v: number) => Math.round(v * 100) / 100;
const iso = (v: unknown) => { const t = v instanceof Date ? v.getTime() : Date.parse(String(v ?? "")); return Number.isFinite(t) ? new Date(t).toISOString() : new Date(0).toISOString(); };

export const toCashflow = (r: Row): Cashflow => ({
  id: r.id == null ? null : Number(r.id), occurred_at: iso(r.occurred_at), amount: Math.abs(Number(r.amount) || 0),
  flow_type: r.flow_type === "withdrawal" ? "withdrawal" : "deposit", note: typeof r.note === "string" ? r.note : "", created_at: iso(r.created_at ?? r.occurred_at),
});
/** Signed amount: deposits positive, withdrawals negative. */
export const signed = (c: Pick<Cashflow, "amount" | "flow_type">) => (c.flow_type === "withdrawal" ? -Math.abs(c.amount) : Math.abs(c.amount));

export function summarizeCashflows(list: Cashflow[]): CashflowSummary {
  let dep = 0, wd = 0;
  for (const c of list) c.flow_type === "withdrawal" ? (wd += Math.abs(c.amount)) : (dep += Math.abs(c.amount));
  return { net_cashflow_usd: r2(dep - wd), total_deposits_usd: r2(dep), total_withdrawals_usd: r2(wd), count: list.length };
}

/** Validates POST input. Returns an error string or normalized values. */
export function parseCashflowInput(b: Row): { amount: number; flow_type: FlowType; occurred_at: string | null; note: string } | string {
  const raw = b.amount ?? b.cash_flow;
  const n = typeof raw === "string" && raw.trim() ? Number(raw) : typeof raw === "number" ? raw : NaN;
  if (!Number.isFinite(n) || n === 0) return "amount must be a non-zero number";
  let flow = b.flow_type;
  if (flow === undefined || flow === null || flow === "") flow = n < 0 ? "withdrawal" : "deposit";
  if (flow !== "deposit" && flow !== "withdrawal") return "flow_type must be deposit|withdrawal";
  if (Math.abs(n) > 1e9) return "amount too large";
  let occurred: string | null = null;
  if (b.occurred_at != null && b.occurred_at !== "") {
    const t = Date.parse(String(b.occurred_at));
    if (!Number.isFinite(t)) return "occurred_at must be an ISO timestamp";
    occurred = new Date(t).toISOString();
  }
  const note = typeof b.note === "string" ? b.note.trim().slice(0, 280) : "";
  return { amount: r2(Math.abs(n)), flow_type: flow, occurred_at: occurred, note };
}

export type EqPoint = { recorded_at: string | null; total_equity: number };
/**
 * Cashflow-adjusted performance. Trading P&L = end - start - net flows inside (start, end].
 * Return % = Modified Dietz: P&L / (start + Σ w_i·CF_i), w_i = fraction of period remaining after the flow.
 */
export function cashflowPerformance(points: EqPoint[], flows: Cashflow[]) {
  const empty = { net_cashflow_usd: 0, total_deposits_usd: 0, total_withdrawals_usd: 0, trading_pnl_usd: 0, trading_return_pct: 0, raw_change_usd: 0, raw_return_pct: 0, high_water_mark_usd: null as number | null, drawdown_from_hwm_pct: 0 };
  if (!points.length) { const t = summarizeCashflows(flows); return { ...empty, net_cashflow_usd: t.net_cashflow_usd, total_deposits_usd: t.total_deposits_usd, total_withdrawals_usd: t.total_withdrawals_usd }; }
  const t0 = Date.parse(points[0].recorded_at ?? ""), t1 = Date.parse(points[points.length - 1].recorded_at ?? "");
  const inside = flows.filter((c) => { const t = Date.parse(c.occurred_at); return Number.isFinite(t) && (!Number.isFinite(t0) || t > t0) && (!Number.isFinite(t1) || t <= t1); });
  const s = summarizeCashflows(inside);
  const start = points[0].total_equity, end = points[points.length - 1].total_equity;
  const raw = r2(end - start);
  const pnl = r2(raw - s.net_cashflow_usd);
  const span = t1 - t0;
  const weighted = inside.reduce((a, c) => a + signed(c) * (span > 0 ? (t1 - Date.parse(c.occurred_at)) / span : 0), 0);
  const denom = start + weighted;
  // HWM on a flow-adjusted basis: equity minus cumulative net deposits to date.
  const sorted = [...inside].sort((a, b) => Date.parse(a.occurred_at) - Date.parse(b.occurred_at));
  let hwm = -Infinity, cum = 0, k = 0, last = 0;
  for (const p of points) {
    const t = Date.parse(p.recorded_at ?? "");
    while (k < sorted.length && Date.parse(sorted[k].occurred_at) <= t) cum += signed(sorted[k++]);
    last = p.total_equity - cum; hwm = Math.max(hwm, last);
  }
  const hwmUsd = r2(hwm + cum);
  return {
    net_cashflow_usd: s.net_cashflow_usd, total_deposits_usd: s.total_deposits_usd, total_withdrawals_usd: s.total_withdrawals_usd,
    trading_pnl_usd: pnl, trading_return_pct: denom > 0 ? r2((pnl / denom) * 100) : 0,
    raw_change_usd: raw, raw_return_pct: start ? r2((raw / start) * 100) : 0,
    high_water_mark_usd: hwmUsd, drawdown_from_hwm_pct: hwm > 0 ? r2(Math.min(0, (last - hwm) / hwm) * 100) : 0,
  };
}

/** Per-point cumulative net cash flow and time-linked trading return % (flows neutralized). */
export function annotatePoints<T extends EqPoint>(points: T[], flows: Cashflow[]) {
  const sorted = [...flows].sort((a, b) => Date.parse(a.occurred_at) - Date.parse(b.occurred_at));
  const t0 = points.length ? Date.parse(points[0].recorded_at ?? "") : NaN;
  let k = 0, cum = 0;
  while (k < sorted.length && Number.isFinite(t0) && Date.parse(sorted[k].occurred_at) <= t0) k++;
  let growth = 1, prev: number | null = null;
  return points.map((p) => {
    const t = Date.parse(p.recorded_at ?? "");
    let step = 0;
    while (k < sorted.length && Date.parse(sorted[k].occurred_at) <= t) step += signed(sorted[k++]);
    cum += step;
    if (prev !== null && prev > 0) growth *= (p.total_equity - step) / prev;
    prev = p.total_equity;
    return { ...p, cash_flow_usd: r2(cum), trading_return_pct: r2((growth - 1) * 100) };
  });
}

export async function loadCashflows(limit = 500): Promise<Cashflow[]> {
  const rows = ((await sql()`SELECT id, occurred_at, amount, flow_type, note, created_at FROM portfolio_cashflows ORDER BY occurred_at DESC, id DESC LIMIT ${limit}`) ?? []) as Row[];
  return rows.filter((r) => r && r.amount !== undefined).map(toCashflow);
}
