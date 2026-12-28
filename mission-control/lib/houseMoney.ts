/** House-Money Scale-Out: trim enough contracts/shares to recover the initial cost, leaving risk-free runners. */
export type HouseMoneyInput = {
  qty: number | null | undefined; avg_entry: number | null | undefined; is_option?: boolean;
  trim_qty?: number | null; scaled_out?: boolean | null; initial_cost_recovered?: boolean | null;
  /** Credit/short exposure: long-debit recovery math does not apply. */
  is_credit?: boolean;
};
export type HouseMoneyStatus = "risk_free_runner" | "partial_trim" | "armed" | "n/a";
export const RISK_FREE_LABEL = "Risk-Free Runner";
export const PARTIAL_TRIM_LABEL = "Partial Trim (Cost Not Yet Recovered)";
export type HouseMoneyScaleOut = {
  eligible: boolean; multiplier: number; trim_qty: number | null; total_cost_basis: number | null;
  trim_target_price: number | null; remaining_runners: number | null; risk_free_runner: boolean;
  status: HouseMoneyStatus; label: string | null;
};

const r4 = (v: number) => Math.round(v * 10000) / 10000;

/** Only a confirmed initial_cost_recovered earns the runner badge; a trim by itself does not prove recovery. */
export function houseMoneyStatus(i: Pick<HouseMoneyInput, "qty" | "scaled_out" | "initial_cost_recovered">): { status: HouseMoneyStatus; label: string | null } {
  const qty = Number(i.qty ?? 0);
  if (i.initial_cost_recovered === true && qty > 0) return { status: "risk_free_runner", label: RISK_FREE_LABEL };
  if (i.scaled_out === true && qty > 0) return { status: "partial_trim", label: PARTIAL_TRIM_LABEL };
  return qty >= 2 ? { status: "armed", label: "Armed" } : { status: "n/a", label: null };
}

export function computeHouseMoneyScaleOut(i: HouseMoneyInput): HouseMoneyScaleOut {
  const multiplier = i.is_option ? 100 : 1;
  const qty = Number(i.qty ?? NaN), entry = i.avg_entry === null || i.avg_entry === undefined ? NaN : Math.abs(Number(i.avg_entry));
  const priced = Number.isFinite(qty) && Number.isFinite(entry) && entry > 0;
  const s = i.is_credit ? { status: "n/a" as const, label: null } : houseMoneyStatus(i);
  const base = { multiplier, total_cost_basis: priced ? r4(entry * qty * multiplier) : null, risk_free_runner: s.status === "risk_free_runner", ...s };
  // A runner or partial trim stays visible at 1 contract (trimmed 1 of 2).
  const trimmed = s.status === "risk_free_runner" || s.status === "partial_trim";
  if (i.is_credit || !Number.isFinite(qty) || qty < (trimmed ? 1 : 2) || (!priced && !trimmed))
    return { ...base, eligible: false, trim_qty: null, trim_target_price: null, remaining_runners: null };
  // Already trimmed: the original basis less actual proceeds is unknown here, so a new target would be a guess.
  if (!priced || qty < 2 || (trimmed && i.scaled_out)) return { ...base, eligible: true, trim_qty: null, trim_target_price: null, remaining_runners: qty };
  const want = i.trim_qty != null && Number.isFinite(Number(i.trim_qty)) ? Math.round(Number(i.trim_qty)) : Math.ceil(qty / 2);
  const trim = Math.min(Math.max(1, want), Math.floor(qty) - 1 >= 1 ? qty - 1 : 1);
  return { ...base, eligible: true, trim_qty: trim, trim_target_price: r4((entry * qty) / trim), remaining_runners: Math.max(0, qty - trim) };
}

type O = Record<string, unknown>;
const bool = (v: unknown): boolean | undefined => (typeof v === "boolean" ? v : v === "true" ? true : v === "false" ? false : undefined);

/** Parses optional house-money fields; returns only keys present (backward compatible), or an error string. */
export function parseHouseMoneyFields(b: O): { scaled_out?: boolean; initial_cost_recovered?: boolean; contracts_trimmed?: number | null } | string {
  const out: { scaled_out?: boolean; initial_cost_recovered?: boolean; contracts_trimmed?: number | null } = {};
  for (const k of ["scaled_out", "initial_cost_recovered"] as const) {
    if (b[k] === undefined || b[k] === null) continue;
    const v = bool(b[k]);
    if (v === undefined) return `${k} must be a boolean`;
    out[k] = v;
  }
  if (b.contracts_trimmed !== undefined) {
    if (b.contracts_trimmed === null || b.contracts_trimmed === "") out.contracts_trimmed = null;
    else {
      const n = Number(b.contracts_trimmed);
      if (!Number.isInteger(n) || n < 0) return "contracts_trimmed must be a non-negative integer";
      out.contracts_trimmed = n;
    }
  }
  return out;
}

/** Normalizes stored/received house-money fields onto a position (always emits the three contract keys). */
export function withHouseMoney<T extends O>(p: T): T & { scaled_out: boolean; initial_cost_recovered: boolean; contracts_trimmed: number | null } {
  const ct = p.contracts_trimmed === null || p.contracts_trimmed === undefined ? null : Number(p.contracts_trimmed);
  return { ...p, scaled_out: bool(p.scaled_out) === true, initial_cost_recovered: bool(p.initial_cost_recovered) === true,
    contracts_trimmed: ct !== null && Number.isFinite(ct) ? ct : null };
}
