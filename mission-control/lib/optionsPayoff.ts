/** Shared Black-Scholes + expiration payoff engine (pure, client + server safe). Contract multiplier 100. */
import { daysToExpiry, flatClock, FLAT_SECS, hms, zeroDteDays } from "./marketCalendar";
import { normalizeLeg, underlyingOf } from "./options";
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
  /** False when the strategy cannot be priced (see `error`): points are empty and netCost/capital are NaN, never $0. */
  valid: boolean; error: string | null;
  /** Set when max loss exceeds the per-trade share of equity (default 25%), or is unlimited. Null without a known equity. */
  guardrailWarning: string | null; riskPctOfEquity: number | null;
  /** Model estimate (lognormal at `iv`) of finishing above breakeven at expiration, in percent. */
  popPct: number | null;
};

export const MULT = 100;
export const DEFAULT_IV = 0.2;
export const RATE = 0.04;
type O = Record<string, any>;
const r2 = (x: number) => Math.round(x * 100) / 100;
const fnum = (v: unknown): number | null => (v === null || v === undefined || v === "" || typeof v === "boolean" || !Number.isFinite(Number(v)) ? null : Number(v));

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

/** Why a position's legs cannot be valued, naming the leg and field; empty when every leg is usable. */
export function legIssues(p: O): string[] {
  const raw = Array.isArray(p?.legs) ? p.legs : [];
  if (!raw.length) return ["No contract legs on this position"];
  return raw.flatMap((x: unknown, i: number) => {
    const l = normalizeLeg(x), miss = [l.strike === null && "strike", !l.option_type && "call/put", !l.side && !(raw.length === 1 && p.side) && "buy/sell side"].filter(Boolean);
    return miss.length ? [`Leg ${i + 1} is missing ${miss.join(", ")}`] : [];
  });
}

/** Normalizes position legs (from /api/positions or /api/portfolio open_positions) into PayoffLegs.
 *  All or nothing: dropping one bad leg would price a spread as a different, unhedged position. */
export function legsFromPosition(p: O): PayoffLeg[] {
  if (legIssues(p).length) return [];
  const raw = p.legs as unknown[], single = raw.length === 1, qty = fnum(p.qty);
  return raw.flatMap((x): PayoffLeg[] => {
    const l = normalizeLeg(x), side = l.side ?? (p.side === "short" ? "sell" : "buy");
    if (l.strike === null || !l.option_type) return [];
    // avg_entry 0 is the legacy "unknown" placeholder, not a free option.
    const entry = l.entry_price ?? (single ? Math.abs(fnum(p.avg_entry) || fnum(p.entry_price) || 0) || null : null);
    return [{ strike: l.strike, option_type: l.option_type, side, qty: l.qty ?? (qty ? Math.abs(qty) : 1), entry_price: entry, mark_price: l.mark_price,
      iv: l.iv || fnum(p.iv) || null, expiry: l.expiry, dte: fnum(l.dte) }];
  });
}

const validPrice = (v: unknown) => { const x = fnum(v); return x !== null && x >= 0; };
/** Debit or credit when the feed omits net_type: structure first, sign of the net as a last resort. */
function inferNetSign(legs: PayoffLeg[], net: number): number {
  if (legs.length && legs.every((l) => l.side === legs[0].side)) return legs[0].side === "buy" ? 1 : -1;
  if (legs.length === 2 && legs[0].option_type === legs[1].option_type && (legs[0].expiry ?? null) === (legs[1].expiry ?? null)) {
    const buy = legs[0].side === "buy" ? legs[0] : legs[1], sell = buy === legs[0] ? legs[1] : legs[0];
    if (buy.strike !== sell.strike) return (buy.option_type === "call") === (buy.strike < sell.strike) ? 1 : -1;
  }
  return Math.sign(net) || 1;
}

/** Net premium paid (+) / received (-) in dollars. Uses leg entries, else position net_debit_credit. Null when neither is complete. */
export function netCost(legs: PayoffLeg[], net?: number | null, netType?: string | null): number | null {
  if (!legs.length) return null;
  if (legs.every((l) => validPrice(l.entry_price))) return r2(legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * (l.entry_price as number) * l.qty * MULT, 0));
  if (net !== null && net !== undefined && Number.isFinite(net)) {
    const sign = netType === "credit" ? -1 : netType === "debit" ? 1 : inferNetSign(legs, net);
    return r2(sign * Math.abs(net) * Math.min(...legs.map((l) => l.qty)) * MULT);
  }
  return null;
}

export type NetPreview = { valid: boolean; error: string | null; missing: string[]; net: number | null; netType: "debit" | "credit" | null };
/** Per-share net for a leg builder. Invalid, naming the unpriced contracts, unless every leg has a real price. */
export function previewNet(legs: PayoffLeg[]): NetPreview {
  const missing = legs.filter((l) => !validPrice(l.entry_price)).map((l) => `${l.side.toUpperCase()} ${l.strike}${l.option_type === "put" ? "P" : "C"}`);
  if (!legs.length || missing.length)
    return { valid: false, error: legs.length ? `No valid price for ${missing.join(", ")}` : "No legs selected", missing, net: null, netType: null };
  const unit = Math.min(...legs.map((l) => l.qty)), net = r2(legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * (l.entry_price as number) * (l.qty / unit), 0));
  return { valid: true, error: null, missing, net: Math.abs(net), netType: net < 0 ? "credit" : "debit" };
}

export const DEFAULT_EQUITY = 254;
export const MAX_RISK_PCT = 25;
const usd = (v: number) => `$${Math.abs(v).toFixed(2)}`;
/** Per-trade limit check. `maxLoss` is negative dollars, null = unlimited. */
export function guardrailWarning(maxLoss: number | null, equity: number | null | undefined, maxRiskPct = MAX_RISK_PCT): string | null {
  if (equity === null || equity === undefined || !Number.isFinite(equity) || equity <= 0) return null;
  const limit = (equity * maxRiskPct) / 100;
  if (maxLoss === null) return `Unlimited max loss exceeds the ${maxRiskPct}% risk limit (${usd(limit)} of ${usd(equity)} equity).`;
  return Math.abs(maxLoss) > limit ? `Max loss ${usd(maxLoss)} is ${Math.round((Math.abs(maxLoss) / equity) * 100)}% of ${usd(equity)} equity, over the ${maxRiskPct}% risk limit (${usd(limit)}).` : null;
}

/** Days left on a leg at `now`: exact expiry clock when known, else its/the strategy's DTE, with 0 DTE as the rest of the session. */
export function legDays(l: Pick<PayoffLeg, "expiry" | "dte">, dte: number, now: Date): number {
  if (l.expiry) return daysToExpiry(l.expiry, now);
  const d = Math.max(0, fnum(l.dte) ?? dte);
  return d > 0 ? d : zeroDteDays(now);
}
const legIv = (l: PayoffLeg, iv: number) => (l.iv && l.iv > MIN_IV ? l.iv : iv);
/** Off-hours feeds report near-zero IV; treat it as missing. */
export const MIN_IV = 0.01;

export function expirationPnl(legs: PayoffLeg[], S: number, cost: number) {
  return legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * intrinsic(l.option_type, S, l.strike) * l.qty * MULT, 0) - cost;
}
export function theoreticalPnl(legs: PayoffLeg[], S: number, cost: number, dteDays: number, iv: number) {
  const t = Math.max(0, dteDays) / 365;
  return legs.reduce((s, l) => s + (l.side === "buy" ? 1 : -1) * blackScholes(l.option_type, S, l.strike, t, legIv(l, iv)) * l.qty * MULT, 0) - cost;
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

export type AnalyzeOpts = {
  spot?: number | null; dte?: number | null; iv?: number | null; net?: number | null; netType?: string | null; range?: [number, number];
  /** Valuation instant (default: now). Pass a later date to value the position on that day. */
  now?: Date;
};
/** Checks shared by curve and heatmap. Returns the front-expiry time in days, or why the strategy cannot be valued. */
function prepare(legs: PayoffLeg[], opts: AnalyzeOpts): { error: string } | { cost: number; days: number } {
  if (!legs.length) return { error: "No contract legs to value" };
  const cost = netCost(legs, opts.net, opts.netType);
  if (cost === null) return { error: `Entry price missing: ${previewNet(legs).error}` };
  if (new Set(legs.map((l) => l.expiry).filter(Boolean)).size > 1) return { error: "Legs with different expirations are not supported by this payoff model" };
  return { cost, days: legDays(legs.find((l) => l.expiry) ?? legs[0], Math.max(0, opts.dte ?? 0), opts.now ?? new Date()) };
}
/** Uniform grid with the nearest interior point snapped onto each anchor, so payoff corners are exact and the count is unchanged. */
function anchoredGrid(lo: number, hi: number, steps: number, anchors: number[]): number[] {
  const xs = Array.from({ length: steps + 1 }, (_, i) => r2(lo + ((hi - lo) * i) / steps)), used = new Set<number>();
  for (const a of anchors) {
    const i = Math.round(((a - lo) / (hi - lo)) * steps);
    if (i > 0 && i < steps && !used.has(i)) { xs[i] = r2(a); used.add(i); }
  }
  return xs;
}
/** Lognormal probability (percent) that the expiration payoff is positive. */
function probabilityOfProfit(legs: PayoffLeg[], cost: number, bes: number[], spot: number | null | undefined, days: number, iv: number): number | null {
  if (!spot || spot <= 0 || days <= 0) return null;
  const v = iv * Math.sqrt(days / 365), mu = Math.log(spot) + (RATE - (iv * iv) / 2) * (days / 365);
  const cdf = (x: number) => (x <= 0 ? 0 : normCdf((Math.log(x) - mu) / v));
  const edges = [0, ...[...bes].sort((a, b) => a - b), Infinity];
  let p = 0;
  for (let i = 0; i < edges.length - 1; i++) {
    const a = edges[i], b = edges[i + 1], mid = b === Infinity ? Math.max(a, ...legs.map((l) => l.strike)) * 2 : (a + b) / 2;
    if (b > a && expirationPnl(legs, mid, cost) > 0) p += (b === Infinity ? 1 : cdf(b)) - cdf(a);
  }
  return Math.round(Math.min(1, Math.max(0, p)) * 1000) / 10;
}

/** Full strategy analysis: curve, breakevens, extremes, R:R, account guardrail. */
export function analyzeStrategy(legs: PayoffLeg[], opts: AnalyzeOpts & { steps?: number; equity?: number | null; maxRiskPct?: number } = {}): PayoffResult {
  const dte = Math.max(0, opts.dte ?? 0), iv = opts.iv && opts.iv > 0 ? opts.iv : DEFAULT_IV;
  const p = prepare(legs, opts);
  if ("error" in p) return { points: [], breakevens: [], maxProfit: null, maxLoss: null, riskRewardRatio: null, netCost: NaN, capital: NaN, dte, iv,
    valid: false, error: p.error, guardrailWarning: null, riskPctOfEquity: null, popPct: null };
  const { cost, days } = p;
  const [lo, hi] = opts.range ?? priceRange(legs, opts.spot);
  const { maxProfit, maxLoss } = extremes(legs, cost);
  const bes = breakevens(legs, cost, 0, Math.max(hi, ...legs.map((l) => l.strike)) * 3);
  const capital = maxLoss !== null && maxLoss < 0 ? -maxLoss : Math.abs(cost);
  const pctOf = (v: number) => (capital > 0 ? r2((v / capital) * 100) : null);
  const points: PayoffPoint[] = anchoredGrid(lo, hi, Math.max(2, opts.steps ?? 120), [...legs.map((l) => l.strike), ...bes]).map((price) => {
    const e = r2(expirationPnl(legs, price, cost)), c = r2(theoreticalPnl(legs, price, cost, days, iv));
    return { price, expirationPnl: e, currentPnl: c, expirationPct: pctOf(e), currentPct: pctOf(c) };
  });
  const riskRewardRatio = maxProfit !== null && maxLoss !== null && maxLoss < 0 ? r2(maxProfit / -maxLoss) : null;
  const eq = opts.equity && opts.equity > 0 ? opts.equity : null;
  return { points, breakevens: bes, maxProfit, maxLoss, riskRewardRatio, netCost: cost, capital, dte, iv, valid: true, error: null,
    guardrailWarning: guardrailWarning(maxLoss, eq, opts.maxRiskPct), riskPctOfEquity: eq && maxLoss !== null ? r2((-maxLoss / eq) * 100) : null,
    popPct: probabilityOfProfit(legs, cost, bes, opts.spot, days, legIv(legs[0], iv)) };
}

/** OptionStrat-style heatmap: price rows x time columns (Now, Mid, Exp) with $ P&L and heat in [-1,1]. Empty when unpriceable. */
export function timeDecayHeatmap(legs: PayoffLeg[], opts: AnalyzeOpts & { rows?: number } = {}): { columns: { label: string; dte: number }[]; rows: HeatRow[]; maxAbs: number } {
  const p = prepare(legs, opts);
  if ("error" in p) return { columns: [], rows: [], maxAbs: 0 };
  const { cost, days } = p, iv = opts.iv && opts.iv > 0 ? opts.iv : DEFAULT_IV;
  const [lo, hi] = opts.range ?? priceRange(legs, opts.spot);
  const n = Math.max(2, opts.rows ?? 9);
  const columns = [{ label: "Now", dte: days }, { label: "Mid", dte: days / 2 }, { label: days < 1 ? "Close" : "Exp", dte: 0 }];
  const prices = anchoredGrid(lo, hi, n - 1, [...(opts.spot ? [opts.spot] : []), ...legs.map((l) => l.strike)]).reverse();
  const raw = prices.map((price) => ({
    price, vals: columns.map((c) => r2(c.dte <= 0 ? expirationPnl(legs, price, cost) : theoreticalPnl(legs, price, cost, c.dte, iv))),
  }));
  const maxAbs = Math.max(1e-9, ...raw.flatMap((r) => r.vals.map(Math.abs)));
  return { columns, maxAbs: r2(maxAbs), rows: raw.map((r) => ({ price: r.price, cells: r.vals.map((pnl, j) => ({ label: columns[j].label, dte: columns[j].dte, pnl, heat: r2(pnl / maxAbs) })) })) };
}

export const FLAT_ET_SECS = FLAT_SECS;
export const MARKET_CLOSED_LABEL = "Market Closed · Next 3:20 PM ET Flat";

/** Countdown to the hard-flat closeout during RTH. 3:20 PM ET; half days keep the same 40-minute buffer. */
export function flatCloseoutCountdown(now: Date): { rth: boolean; seconds: number | null; label: string; flat: boolean } {
  const c = flatClock(now);
  if (c.phase === "flatten") return { rth: true, seconds: 0, label: `${c.cutoff} passed · Be flat`, flat: true };
  if (c.phase === "counting" && c.seconds !== null) return { rth: true, seconds: c.seconds, flat: false, label: `${hms(c.seconds)} to ${c.cutoff} flat` };
  return { rth: false, seconds: null, label: MARKET_CLOSED_LABEL, flat: false };
}

export type WhatIfPreset = {
  id: string; name: string; underlying: "SPY" | "QQQ"; spot: number; dte: number; iv: number; legs: PayoffLeg[]; net_type: "debit" | "credit";
  /** "illustrative" when no live quote was available and a placeholder spot was used. */
  spotSource: "live" | "illustrative"; maxLoss: number | null; guardrailWarning: string | null;
};

/** What-If presets anchored to live SPY / QQQ and sized for the account: $1-wide, max loss about $60 or less.
 *  Premiums are Black-Scholes theoretical (not trades). */
export function whatIfPresets(spy: number | null | undefined, qqq: number | null | undefined, vix?: number | null, opts: { equity?: number | null; now?: Date } = {}): WhatIfPreset[] {
  const iv = defaultIv(vix), now = opts.now ?? new Date(), equity = opts.equity && opts.equity > 0 ? opts.equity : DEFAULT_EQUITY;
  const S = spy && spy > 0 ? spy : 600, Q = qqq && qqq > 0 ? qqq : 520;
  // Below about $240 equity 25% is tighter than $60; below $200 no sensible $1-wide credit fits, so the warning takes over.
  const budget = Math.max(50, Math.min(60, (equity * MAX_RISK_PCT) / 100));
  type Kind = PayoffLeg["option_type"];
  const leg = (spot: number, dte: number, strike: number, option_type: Kind, side: PayoffLeg["side"]): PayoffLeg =>
    ({ strike, option_type, side, qty: 1, iv: null, entry_price: r2(blackScholes(option_type, spot, strike, legDays({}, dte, now) / 365, iv)) });
  /** $1-wide credit vertical: the furthest-OTM short strike that still collects `credit`. */
  const credit = (spot: number, dte: number, kind: Kind, min: number): PayoffLeg[] => {
    const dir = kind === "put" ? 1 : -1, atm = Math.round(spot);
    let legs: PayoffLeg[] = [];
    for (let i = -Math.ceil(spot * 0.1); i <= Math.ceil(spot * 0.1); i++) {
      const k = atm + dir * i;
      legs = [leg(spot, dte, k, kind, "sell"), leg(spot, dte, k - dir, kind, "buy")];
      if (-(netCost(legs) ?? 0) >= min * MULT) break;
    }
    return legs;
  };
  /** Long call at or above the money whose premium fits the budget. */
  const longCall = (spot: number, dte: number): PayoffLeg[] => {
    let l = leg(spot, dte, Math.round(spot), "call", "buy");
    for (let i = 1; (l.entry_price ?? 0) * MULT > budget && i < spot * 0.2; i++) l = leg(spot, dte, Math.round(spot) + i, "call", "buy");
    return [l];
  };
  const mk = (id: string, name: string, u: "SPY" | "QQQ", dte: number, legs: PayoffLeg[]): WhatIfPreset => {
    const live = u === "SPY" ? spy : qqq, cost = netCost(legs), maxLoss = cost === null ? null : extremes(legs, cost).maxLoss;
    return { id, name, underlying: u, spot: r2(u === "SPY" ? S : Q), dte, iv, legs, net_type: (cost ?? 0) < 0 ? "credit" : "debit",
      spotSource: live && live > 0 ? "live" : "illustrative", maxLoss, guardrailWarning: guardrailWarning(maxLoss, equity) };
  };
  const minCredit = 1 - budget / 100, atm = Math.round(S);
  return [
    mk("spy-bull-put", "SPY Bull Put Credit Spread", "SPY", 0, credit(S, 0, "put", minCredit)),
    mk("spy-call-debit", "SPY Call Debit Spread", "SPY", 2, [leg(S, 2, atm, "call", "buy"), leg(S, 2, atm + 1, "call", "sell")]),
    mk("qqq-0dte-call", "QQQ 0DTE Long Call", "QQQ", 0, longCall(Q, 0)),
    mk("spy-iron-condor", "SPY Iron Condor", "SPY", 0, [...credit(S, 0, "put", minCredit / 2).reverse(), ...credit(S, 0, "call", minCredit / 2)]),
    mk("qqq-bull-put", "QQQ Bull Put Credit Spread", "QQQ", 0, credit(Q, 0, "put", minCredit)),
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

/** Position Greeks. Each leg uses its own expiry clock and IV. Theta $/hr is a real one-hour reprice (spot and IV held),
 *  so near expiry it can never exceed the time value left. */
export function computePositionGreeks(legs: PayoffLeg[], underlying: number, ivFallback?: number, dteDays?: number, r: number = RATE, now: Date = new Date()): GreeksSnapshot {
  const fallback = ivFallback && ivFallback > MIN_IV ? ivFallback : DEFAULT_IV;
  const front = legs.map((l) => l.expiry).filter((e): e is string => !!e).sort()[0];
  const firstDte = legs.map((l) => fnum(l.dte)).find((d) => d !== null);
  const dte = Math.max(0, dteDays ?? firstDte ?? (front ? Math.floor(daysToExpiry(front, now)) : 0));
  let delta = 0, gamma = 0, vega = 0, day = 0, hour = 0;
  for (const l of legs) {
    const w = (l.side === "buy" ? 1 : -1) * (l.qty ?? 1) * MULT, sigma = legIv(l, fallback), d = legDays(l, dte, now);
    if (d <= 0) continue; // expired: no remaining sensitivity
    const px = (days: number) => blackScholes(l.option_type, underlying, l.strike, Math.max(0, days) / 365, sigma, r);
    const g = bsGreeks(l.option_type, underlying, l.strike, d / 365, sigma, r);
    delta += w * g.delta; gamma += w * g.gamma; vega += w * g.vega;
    day += w * (d > 1 ? g.theta : px(0) - px(d)); hour += w * (px(d - 1 / 24) - px(d));
  }
  const thetaPerDay = r2(day), thetaPerHour = r2(hour);
  const thetaDirection = hour > 0.005 ? "for" : hour < -0.005 ? "against" : "neutral";
  const ivs = [...new Set(legs.map((l) => legIv(l, fallback)))];
  const ivUsed = ivs.length ? ivs.reduce((a, b) => a + b, 0) / ivs.length : fallback;
  return { delta: r2(delta), gamma: Math.round(gamma * 10000) / 10000, vega: r2(vega), thetaPerDay, thetaPerHour, thetaDirection, ivUsed, dteDays: dte };
}

export type GreeksInput = { legs: PayoffLeg[]; underlying: number | null; iv: number; ivSource: "leg" | "position" | "vix" | "default"; dte: number | null; missing: string | null };
/** Everything a Greeks view needs from a raw position: normalized legs, underlying quote and an IV that always resolves
 *  (leg -> position -> VIX -> 20%). `missing` names the exact blocker. `prices` is a symbol->price map or market snapshots. */
export function greeksInput(p: O, prices: Map<string, number | null> | O[], vix?: number | null): GreeksInput {
  const px = new Map<string, number | null>();
  if (Array.isArray(prices)) for (const m of prices) px.set(String(m?.symbol ?? "").toUpperCase(), fnum(m?.price));
  else for (const [k, v] of prices) px.set(k.toUpperCase(), fnum(v));
  const u = underlyingOf(p), legs = legsFromPosition(p), issues = legIssues(p);
  const underlying = [px.get(u), fnum(p.underlying_price), fnum(p.last_close)].find((v): v is number => typeof v === "number" && v > 0) ?? null;
  const raw = (Array.isArray(p.legs) ? p.legs : []).map((l: unknown) => normalizeLeg(l).iv).find((v: number | null) => v !== null && v > MIN_IV) ?? null;
  const own = fnum(p.iv), gauge = vix ?? px.get("VIX") ?? px.get("^VIX") ?? null;
  const [iv, ivSource] = raw ? [raw, "leg" as const] : own && own > MIN_IV ? [own, "position" as const] : gauge && gauge > 0 ? [gauge / 100, "vix" as const] : [DEFAULT_IV, "default" as const];
  const missing = issues.length ? issues.join("; ") : underlying === null ? `No price for ${u || "the underlying"}` : null;
  return { legs, underlying, iv, ivSource, dte: fnum(p.dte), missing };
}
/** Greeks straight from a raw position row; null only when `greeksInput(...).missing` is set. */
export function greeksForPosition(p: O, prices: Map<string, number | null> | O[], vix?: number | null, now: Date = new Date()): GreeksSnapshot | null {
  const g = greeksInput(p, prices, vix);
  return g.missing || g.underlying === null ? null : computePositionGreeks(g.legs, g.underlying, g.iv, g.dte ?? undefined, RATE, now);
}
