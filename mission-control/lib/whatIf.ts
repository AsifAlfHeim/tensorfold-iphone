/** Instant what-if: projected P&L for an underlying % move. */
export const WHAT_IF_PRESETS = [-2, -1, -0.5, 0, 0.5, 1, 2] as const;
export const WHAT_IF_MIN = -5, WHAT_IF_MAX = 5;
export type WhatIfInput = {
  spot: number | null; qty?: number | null; multiplier?: number | null;
  delta?: number | null; gamma?: number | null; // position-level per-share Greeks (already signed for side)
  legs?: { type: "call" | "put" | "stock"; strike?: number; qty: number; side?: "long" | "short" }[];
  cost?: number | null; // net debit (+) / credit (-) paid for the whole position, USD
  marketValue?: number | null; equity?: number | null;
};
export type WhatIfResult = { movePct: number; newSpot: number | null; pnl: number | null; method: "delta-gamma" | "intrinsic" | "linear" | "none"; pctOfPosition: number | null; pctOfEquity: number | null };
const r2 = (v: number) => Math.round(v * 100) / 100;
export const clampMove = (v: number) => Math.max(WHAT_IF_MIN, Math.min(WHAT_IF_MAX, Number.isFinite(v) ? v : 0));

export function projectWhatIf(i: WhatIfInput, movePctRaw: number): WhatIfResult {
  const movePct = clampMove(movePctRaw);
  const spot = i.spot != null && i.spot > 0 ? i.spot : null;
  const none: WhatIfResult = { movePct, newSpot: null, pnl: null, method: "none", pctOfPosition: null, pctOfEquity: null };
  if (spot == null) return none;
  const dS = spot * (movePct / 100), newSpot = r2(spot + dS);
  const mult = i.multiplier ?? 100, qty = i.qty ?? 1;
  let pnl: number | null = null; let method: WhatIfResult["method"] = "none";
  if (i.delta != null && Number.isFinite(i.delta)) {
    pnl = (i.delta * dS + 0.5 * (i.gamma ?? 0) * dS * dS) * mult * qty; method = "delta-gamma";
  } else if (i.legs?.length && i.cost != null) {
    const val = (S: number) => i.legs!.reduce((a, l) => {
      const sgn = l.side === "short" ? -1 : 1;
      const v = l.type === "stock" ? S : l.type === "call" ? Math.max(0, S - (l.strike ?? 0)) : Math.max(0, (l.strike ?? 0) - S);
      return a + sgn * v * l.qty * (l.type === "stock" ? 1 : mult);
    }, 0);
    pnl = val(newSpot) - i.cost; method = "intrinsic";
  } else if (i.marketValue != null) { pnl = i.marketValue * (movePct / 100); method = "linear"; }
  if (pnl == null) return none;
  pnl = r2(pnl) || 0;
  const basis = Math.abs(i.marketValue ?? i.cost ?? 0);
  return { movePct, newSpot, pnl, method, pctOfPosition: basis > 0 ? r2((pnl / basis) * 100) : null, pctOfEquity: i.equity && i.equity > 0 ? r2((pnl / i.equity) * 100) : null };
}
export const methodLabel = (m: WhatIfResult["method"]) => (m === "delta-gamma" ? "Δ/Γ approx" : m === "intrinsic" ? "Intrinsic payoff" : m === "linear" ? "Linear" : "No data");
