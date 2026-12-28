/** Options-implied daily 1σ expected move. Never fabricates: returns null when no honest input exists. */
export type MoveSource = "ATM IV" | "ATM Straddle" | "VIX 1σ" | "Est. HV";
export type ExpectedMove = { price: number; move: number; pct: number; upper: number; lower: number; source: MoveSource; iv: number | null };
export const TRADING_DAYS = 252;
const r2 = (v: number) => Math.round(v * 100) / 100;
const pos = (v: unknown) => { const n = Number(v); return v != null && v !== "" && Number.isFinite(n) && n > 0 ? n : null; };
/** IV may arrive as 0.18 or 18 — normalize to a decimal. */
export const normIv = (v: unknown) => { const n = pos(v); return n == null ? null : n > 3 ? n / 100 : n; };

export function dailyMoveFromIv(price: number, iv: number) { return price * (iv / Math.sqrt(TRADING_DAYS)); }

/** Daily log-return stdev annualized → HV (decimal). Needs ≥ 10 closes. */
export function historicalVol(closes: number[]): number | null {
  const c = closes.filter((x) => x > 0);
  if (c.length < 10) return null;
  const rets = c.slice(1).map((x, i) => Math.log(x / c[i]));
  const m = rets.reduce((a, b) => a + b, 0) / rets.length;
  const v = rets.reduce((a, b) => a + (b - m) ** 2, 0) / (rets.length - 1);
  return Math.sqrt(v) * Math.sqrt(TRADING_DAYS);
}

/** Priority: ATM IV → ATM straddle (×0.85 ≈ 1σ, scaled to 1 day) → VIX (SPY; QQQ uses VIX×1.2 proxy noted as VIX) → HV. */
export function computeExpectedMove(input: { symbol?: string; price: unknown; atmIv?: unknown; straddle?: unknown; straddleDte?: unknown; vix?: unknown; closes?: number[] }): ExpectedMove | null {
  const price = pos(input.price);
  if (price == null) return null;
  const build = (move: number, source: MoveSource, iv: number | null): ExpectedMove =>
    ({ price, move: r2(move), pct: r2((move / price) * 100), upper: r2(price + move), lower: r2(price - move), source, iv: iv == null ? null : Math.round(iv * 10000) / 10000 });
  const iv = normIv(input.atmIv);
  if (iv != null) return build(dailyMoveFromIv(price, iv), "ATM IV", iv);
  const st = pos(input.straddle);
  if (st != null) { const d = Math.max(1, pos(input.straddleDte) ?? 1); return build((st * 0.85) / Math.sqrt(d), "ATM Straddle", null); }
  const vix = normIv(input.vix);
  const sym = String(input.symbol ?? "").toUpperCase();
  if (vix != null && (sym === "SPY" || sym === "QQQ" || sym === "")) { const v = sym === "QQQ" ? vix * 1.2 : vix; return build(dailyMoveFromIv(price, v), "VIX 1σ", v); }
  const hv = input.closes ? historicalVol(input.closes) : null;
  if (hv != null) return build(dailyMoveFromIv(price, hv), "Est. HV", hv);
  return null;
}
export const EXPECTED_MOVE_SYMBOLS = ["SPY", "QQQ"];
export const formatExpectedMove = (m: ExpectedMove) => `±$${m.move.toFixed(2)} (±${m.pct.toFixed(2)}%)`;
