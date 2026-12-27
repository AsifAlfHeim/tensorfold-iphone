/** House-Money Scale-Out: trim enough contracts/shares to recover the initial cost, leaving risk-free runners. */
export type HouseMoneyInput = {
  qty: number | null | undefined; avg_entry: number | null | undefined; is_option?: boolean;
  trim_qty?: number | null; scaled_out?: boolean | null; initial_cost_recovered?: boolean | null;
};
export type HouseMoneyScaleOut = {
  eligible: boolean; multiplier: number; trim_qty: number | null; total_cost_basis: number | null;
  trim_target_price: number | null; remaining_runners: number | null; risk_free_runner: boolean;
};

const r4 = (v: number) => Math.round(v * 10000) / 10000;

export function computeHouseMoneyScaleOut(i: HouseMoneyInput): HouseMoneyScaleOut {
  const multiplier = i.is_option ? 100 : 1;
  const riskFree = Boolean(i.scaled_out || i.initial_cost_recovered);
  const qty = Number(i.qty), entry = Math.abs(Number(i.avg_entry));
  if (!Number.isFinite(qty) || qty < 2 || !Number.isFinite(entry) || i.avg_entry === null || i.avg_entry === undefined)
    return { eligible: false, multiplier, trim_qty: null, total_cost_basis: Number.isFinite(qty) && Number.isFinite(entry) && i.avg_entry != null ? r4(entry * qty * multiplier) : null,
      trim_target_price: null, remaining_runners: null, risk_free_runner: riskFree };
  const want = i.trim_qty != null && Number.isFinite(Number(i.trim_qty)) ? Math.round(Number(i.trim_qty)) : Math.ceil(qty / 2);
  const trim = Math.min(Math.max(1, want), Math.floor(qty) - 1 >= 1 ? qty - 1 : 1);
  return {
    eligible: true, multiplier, trim_qty: trim, total_cost_basis: r4(entry * qty * multiplier),
    trim_target_price: r4((entry * qty) / trim), remaining_runners: Math.max(0, qty - trim), risk_free_runner: riskFree,
  };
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
