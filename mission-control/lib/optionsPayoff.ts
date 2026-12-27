/** Shared Black-Scholes + expiration payoff engine (pure, client + server safe). Contract multiplier 100. */
export type PayoffLeg = {
  strike: number; option_type: "call" | "put"; side: "buy" | "sell"; qty: number;
  entry_price: number | null; mark_price?: number | null; iv?: number | null; expiry?: string | null; dte?: number | null;
};
export type PayoffPoint = { price: number; expirationPnl: number; currentPnl: number; expirationPct: number | null; currentPct: number | null };
export type HeatCell = { label: string; dte: number; pnl: number; heat: number };
export type HeatRow = { price: number; cells: HeatCell[] };
export type PayoffResult = {
  points: PayoffPoint[]; breakevens: number[]; maxProfit: number | null; maxLoss: number | null;
  riskRewardRatio: number | null; netCost: number; capital: number; dte: number; iv: number;
};

export const MULT = 100;
export const DEFAULT_IV = 0.2;
export const RATE = 0.04;
type O = Record<string, any>;
const r2 = (x: number) => Math.round(x * 100) / 100;
const fnum = (v: unknown): number | null => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));

/** Standard normal CDF via Abramowitz & Stegun 26.2.17 (|err| < 7.5e-8). */
export function normCdf(x: number): number {
  if (!Number.isFinite(x)) return x > 0 ? 1 : 0;
  const k = 1 / (1 + 0.2316419 * Math.abs(x));
  const poly = k * (0.31938153 + k * (-0.356563782 + k * (1.781477937 + k * (-1.821255978 + k * 1.330274429))));
  const pdf = Math.exp(-0.5 * x * x) / Math.sqrt(2 * Math.PI);
  const c = 1 - pdf * poly;
  return x >= 0 ? c : 1 - c;
}

/** Black-Scholes price per share. t in years, sigma decimal. t<=0 or sigma<=0 -> intrinsic (discounted forward when sigma 0). */
export function blackScholes(type: "call" | "put", S: number, K: number, t: number, sigma: number, r = RATE): number {
  if (t <= 0 || sigma <= 0 || S <= 0) return intrinsic(type, S, K);
  const sq = sigma * Math.sqrt(t);
  const d1 = (Math.log(S / K) + (r + (sigma * sigma) / 2) * t) / sq, d2 = d1 - sq;
  return type === "call" ? S * normCdf(d1) - K * Math.exp(-r * t) * normCdf(d2)
    : K * Math.exp(-r * t) * normCdf(-d2) - S * normCdf(-d1);
}
export const intrinsic = (type: "call" | "put", S: number, K: number) => Math.max(0, type === "call" ? S - K : K - S);

/** Default IV: live VIX/100 when known, else 0.20. */
export const defaultIv = (vix?: number | null) => (vix && vix > 0 ? vix / 100 : DEFAULT_IV);

/** Normalizes position legs (from /api/positions or /api/portfolio open_positions) into PayoffLegs. */
export function legsFromPosition(p: O): PayoffLeg[] {
  const legs = Array.isArray(p?.legs) ? p.legs : [];
  const out: PayoffLeg[] = [];
  for (const l of legs) {
    const strike = fnum(l?.strike);
    const ot = String(l?.option_type ?? "").toLowerCase(), sd = String(l?.side ?? "").toLowerCase();
    if (strike === null || (ot !== "call" && ot !== "put") || (sd !== "buy" && sd !== "sell")) continue;
    out.push({ strike, option_type: ot, side: sd, qty: fnum(l.qty) ?? 1, entry_price: fnum(l.entry_price), mark_price: fnum(l.mark_price),
      iv: fnum(l.iv ?? l.implied_volatility), expiry: l.expiry ?? null });
  }
  // Fill missing per-leg entries from net_debit_credit when exactly one leg lacks it is ambiguous; keep null -> treated as 0 cost.
  return out;
}

/** Net premium paid (+) / received (-) in dollars. Uses leg entries, else position net_debit_credit. */
export function netCost(legs: PayoffLeg[], net?: number | null, netType?: string | null): number {
  if (legs.length && legs.every((l) => l.entry_price !== null)) return r2(legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * (l.entry_price as number) * l.qty * MULT, 0));
  if (net !== null && net !== undefined && Number.isFinite(net)) {
    const q = legs.length ? Math.min(...legs.map((l) => l.qty)) : 1;
    const sign = netType === "credit" ? -1 : netType === "debit" ? 1 : Math.sign(net) || 1;
    return r2(sign * Math.abs(net) * q * MULT);
  }
  return 0;
}

export function expirationPnl(legs: PayoffLeg[], S: number, cost: number) {
  return legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * intrinsic(l.option_type, S, l.strike) * l.qty * MULT, 0) - cost;
}
export function theoreticalPnl(legs: PayoffLeg[], S: number, cost: number, dteDays: number, iv: number) {
  const t = Math.max(0, dteDays) / 365;
  return legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * blackScholes(l.option_type, S, l.strike, t, l.iv ?? iv) * l.qty * MULT, 0) - cost;
}

/** Exact breakevens of the piecewise-linear expiration payoff (scan kinks + linear interpolation). */
export function breakevens(legs: PayoffLeg[], cost: number, lo: number, hi: number): number[] {
  const ks = [...new Set([lo, ...legs.map((l) => l.strike), hi])].filter((k) => k >= lo && k <= hi).sort((a, b) => a - b);
  const out: number[] = [];
  for (let i = 0; i < ks.length - 1; i++) {
    const a = ks[i], b = ks[i + 1], fa = expirationPnl(legs, a, cost), fb = expirationPnl(legs, b, cost);
    if (fa === 0 && !out.some((x) => Math.abs(x - a) < 1e-6)) out.push(a);
    if ((fa < 0 && fb > 0) || (fa > 0 && fb < 0)) out.push(a + ((b - a) * -fa) / (fb - fa));
  }
  const last = ks[ks.length - 1];
  if (ks.length && expirationPnl(legs, last, cost) === 0 && !out.some((x) => Math.abs(x - last) < 1e-6)) out.push(last);
  return out.map(r2);
}

/** Max profit / loss at expiration. null = unlimited (slope beyond the extreme strikes). */
export function extremes(legs: PayoffLeg[], cost: number) {
  const ks = legs.map((l) => l.strike);
  const cands = [0, ...ks].map((s) => expirationPnl(legs, s, cost));
  const upSlope = legs.reduce((s, l) => s + (l.option_type === "call" ? (l.side === "buy" ? 1 : -1) * l.qty : 0), 0);
  const maxProfit = upSlope > 0 ? null : Math.max(...cands);
  const maxLossRaw = upSlope < 0 ? null : Math.min(...cands);
  return { maxProfit: maxProfit === null ? null : r2(maxProfit), maxLoss: maxLossRaw === null ? null : r2(Math.min(0, maxLossRaw)) };
}

export function priceRange(legs: PayoffLeg[], spot?: number | null): [number, number] {
  const ks = legs.map((l) => l.strike);
  const c = spot && spot > 0 ? spot : ks.length ? (Math.min(...ks) + Math.max(...ks)) / 2 : 100;
  const lo = Math.min(c, ...ks), hi = Math.max(c, ...ks);
  const span = Math.max(hi - lo, c * 0.04);
  return [Math.max(0.01, r2(lo - span * 0.6)), r2(hi + span * 0.6)];
}

/** Full strategy analysis: curve, breakevens, extremes, R:R. */
export function analyzeStrategy(legs: PayoffLeg[], opts: { spot?: number | null; dte?: number | null; iv?: number | null; net?: number | null; netType?: string | null; steps?: number; range?: [number, number] } = {}): PayoffResult {
  const cost = netCost(legs, opts.net, opts.netType);
  const dte = Math.max(0, opts.dte ?? 0), iv = opts.iv && opts.iv > 0 ? opts.iv : DEFAULT_IV;
  const [lo, hi] = opts.range ?? priceRange(legs, opts.spot);
  const steps = Math.max(2, opts.steps ?? 120);
  const { maxProfit, maxLoss } = extremes(legs, cost);
  const capital = maxLoss !== null && maxLoss < 0 ? -maxLoss : Math.abs(cost);
  const pctOf = (v: number) => (capital > 0 ? r2((v / capital) * 100) : null);
  const points: PayoffPoint[] = [];
  for (let i = 0; i <= steps; i++) {
    const price = r2(lo + ((hi - lo) * i) / steps);
    const e = r2(expirationPnl(legs, price, cost)), c = r2(theoreticalPnl(legs, price, cost, dte, iv));
    points.push({ price, expirationPnl: e, currentPnl: c, expirationPct: pctOf(e), currentPct: pctOf(c) });
  }
  const riskRewardRatio = maxProfit !== null && maxLoss !== null && maxLoss < 0 ? r2(maxProfit / -maxLoss) : null;
  return { points, breakevens: breakevens(legs, cost, 0, Math.max(hi, ...legs.map((l) => l.strike)) * 3), maxProfit, maxLoss, riskRewardRatio, netCost: cost, capital, dte, iv };
}

/** OptionStrat-style heatmap: price rows x time columns (Now, Mid, Exp) with $ P&L and heat in [-1,1]. */
export function timeDecayHeatmap(legs: PayoffLeg[], opts: { spot?: number | null; dte?: number | null; iv?: number | null; net?: number | null; netType?: string | null; rows?: number; range?: [number, number] } = {}): { columns: { label: string; dte: number }[]; rows: HeatRow[]; maxAbs: number } {
  const cost = netCost(legs, opts.net, opts.netType);
  const dte = Math.max(0, opts.dte ?? 0), iv = opts.iv && opts.iv > 0 ? opts.iv : DEFAULT_IV;
  const [lo, hi] = opts.range ?? priceRange(legs, opts.spot);
  const n = Math.max(2, opts.rows ?? 9);
  const columns = dte > 0 ? [{ label: "Now", dte }, { label: "Mid", dte: r2(dte / 2) }, { label: "Exp", dte: 0 }]
    : [{ label: "Now", dte: 0.25 }, { label: "Mid", dte: 0.125 }, { label: "Close", dte: 0 }];
  const raw = Array.from({ length: n }, (_, i) => r2(hi - ((hi - lo) * i) / (n - 1))).map((price) => ({
    price, vals: columns.map((c) => r2(c.dte <= 0 ? expirationPnl(legs, price, cost) : theoreticalPnl(legs, price, cost, c.dte, iv))),
  }));
  const maxAbs = Math.max(1e-9, ...raw.flatMap((r) => r.vals.map(Math.abs)));
  return { columns, maxAbs: r2(maxAbs), rows: raw.map((r) => ({ price: r.price, cells: r.vals.map((pnl, j) => ({ label: columns[j].label, dte: columns[j].dte, pnl, heat: r2(pnl / maxAbs) })) })) };
}

/** Wall-clock America/New_York parts. */
function et(now: Date) {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", weekday: "short", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" })
    .formatToParts(now).map((x) => [x.type, x.value]));
  return { wd: p.weekday as string, secs: Number(p.hour) * 3600 + Number(p.minute) * 60 + Number(p.second) };
}
export const FLAT_ET_SECS = 15 * 3600 + 20 * 60;
export const MARKET_CLOSED_LABEL = "Market Closed · Next 3:20 PM ET Flat";

/** Countdown to the 3:20 PM ET flat closeout during RTH (Mon-Fri 9:30-16:00 ET). */
export function flatCloseoutCountdown(now: Date): { rth: boolean; seconds: number | null; label: string; flat: boolean } {
  const { wd, secs } = et(now);
  const rth = wd !== "Sat" && wd !== "Sun" && secs >= 9.5 * 3600 && secs < 16 * 3600;
  if (!rth) return { rth: false, seconds: null, label: MARKET_CLOSED_LABEL, flat: false };
  if (secs >= FLAT_ET_SECS) return { rth: true, seconds: 0, label: "3:20 PM ET passed · Be flat", flat: true };
  const left = FLAT_ET_SECS - secs, h = Math.floor(left / 3600), m = Math.floor((left % 3600) / 60), s = left % 60;
  return { rth: true, seconds: left, flat: false, label: `${h}h ${String(m).padStart(2, "0")}m ${String(s).padStart(2, "0")}s to 3:20 PM ET flat` };
}

export type WhatIfPreset = { id: string; name: string; underlying: "SPY" | "QQQ"; spot: number; dte: number; iv: number; legs: PayoffLeg[]; net_type: "debit" | "credit" };
const rnd = (x: number, step: number) => Math.round(x / step) * step;

/** What-If presets anchored to live SPY / QQQ. Premiums are Black-Scholes theoretical (not trades). */
export function whatIfPresets(spy: number | null | undefined, qqq: number | null | undefined, vix?: number | null): WhatIfPreset[] {
  const iv = defaultIv(vix);
  const S = spy && spy > 0 ? spy : 600, Q = qqq && qqq > 0 ? qqq : 520;
  const k = (s: number) => rnd(s, 1);
  const leg = (spot: number, dte: number, strike: number, option_type: "call" | "put", side: "buy" | "sell"): PayoffLeg =>
    ({ strike, option_type, side, qty: 1, iv: null, entry_price: r2(blackScholes(option_type, spot, strike, dte / 365, iv)) });
  const mk = (id: string, name: string, u: "SPY" | "QQQ", spot: number, dte: number, legs: PayoffLeg[]): WhatIfPreset => {
    const cost = netCost(legs);
    return { id, name, underlying: u, spot: r2(spot), dte, iv, legs, net_type: cost < 0 ? "credit" : "debit" };
  };
  return [
    mk("spy-bull-put", "SPY Bull Put Credit Spread", "SPY", S, 7, [leg(S, 7, k(S * 0.98), "put", "sell"), leg(S, 7, k(S * 0.98) - 5, "put", "buy")]),
    mk("spy-call-debit", "SPY Call Debit Spread", "SPY", S, 7, [leg(S, 7, k(S), "call", "buy"), leg(S, 7, k(S) + 5, "call", "sell")]),
    mk("qqq-0dte-call", "QQQ 0DTE Long Call", "QQQ", Q, 0, [{ ...leg(Q, 0.25, k(Q), "call", "buy") }]),
    mk("spy-iron-condor", "SPY Iron Condor", "SPY", S, 14, [
      leg(S, 14, k(S * 0.97) - 5, "put", "buy"), leg(S, 14, k(S * 0.97), "put", "sell"),
      leg(S, 14, k(S * 1.03), "call", "sell"), leg(S, 14, k(S * 1.03) + 5, "call", "buy")]),
  ];
}

/** Round 5: live position Greeks (dollar-scaled: 100x multiplier, +1 long / -1 short, x qty). */
export interface GreeksSnapshot { delta: number; gamma: number; vega: number; thetaPerDay: number; thetaPerHour: number; thetaDirection: "for" | "against" | "neutral"; ivUsed: number; dteDays: number; }

export const normPdf = (x: number) => Math.exp(-0.5 * x * x) / Math.sqrt(2 * Math.PI);

/** Per-share Black-Scholes Greeks. vega per 1 vol point, theta per calendar day. */
export function bsGreeks(type: "call" | "put", S: number, K: number, t: number, sigma: number, r = RATE) {
  if (t <= 0 || sigma <= 0 || S <= 0 || K <= 0) {
    const itm = type === "call" ? S > K : S < K;
    return { delta: itm ? (type === "call" ? 1 : -1) : 0, gamma: 0, vega: 0, theta: 0 };
  }
  const sq = sigma * Math.sqrt(t);
  const d1 = (Math.log(S / K) + (r + (sigma * sigma) / 2) * t) / sq, d2 = d1 - sq;
  const pdf = normPdf(d1), disc = Math.exp(-r * t);
  const delta = type === "call" ? normCdf(d1) : normCdf(d1) - 1;
  const gamma = pdf / (S * sq);
  const vega = (S * pdf * Math.sqrt(t)) / 100;
  const decay = -(S * pdf * sigma) / (2 * Math.sqrt(t));
  const thetaYr = type === "call" ? decay - r * K * disc * normCdf(d2) : decay + r * K * disc * normCdf(-d2);
  return { delta, gamma, vega, theta: thetaYr / 365 };
}

export function computePositionGreeks(legs: PayoffLeg[], underlying: number, ivFallback?: number, dteDays?: number, r: number = RATE): GreeksSnapshot {
  const ivUsed = ivFallback && ivFallback > 0 ? ivFallback : DEFAULT_IV;
  const firstDte = legs.map((l) => fnum(l.dte)).find((d) => d !== null);
  const dte = Math.max(0, dteDays ?? firstDte ?? 0);
  let delta = 0, gamma = 0, vega = 0, theta = 0;
  for (const l of legs) {
    const w = (l.side === "buy" ? 1 : -1) * (l.qty ?? 1) * MULT;
    const ld = fnum(l.dte) ?? dte;
    // 0DTE: floor at ~1 trading hour so theta/gamma stay meaningful intraday.
    const t = Math.max(ld, 1 / 24) / 365;
    const g = bsGreeks(l.option_type, underlying, l.strike, t, l.iv && l.iv > 0 ? l.iv : ivUsed, r);
    delta += w * g.delta; gamma += w * g.gamma; vega += w * g.vega; theta += w * g.theta;
  }
  const thetaPerDay = r2(theta), thetaPerHour = r2(theta / 6.5);
  const thetaDirection = thetaPerHour > 0.01 ? "for" : thetaPerHour < -0.01 ? "against" : "neutral";
  return { delta: r2(delta), gamma: Math.round(gamma * 10000) / 10000, vega: r2(vega), thetaPerDay, thetaPerHour, thetaDirection, ivUsed, dteDays: dte };
}
