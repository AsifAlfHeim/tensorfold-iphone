/** Round 5: deterministic 0-100 setup confluence score across 6 weighted factors. Pure; null-safe. */
export interface ConfluenceFactor { id: string; label: string; points: number; maxPoints: number; status: "bullish" | "bearish" | "neutral"; detail: string; }
export interface ConfluenceResult { score: number; grade: "A+" | "A" | "B+" | "B" | "C"; bias: "bullish" | "bearish" | "neutral"; summary: string; factors: ConfluenceFactor[];
  /** True when too little market data exists to grade; show "Insufficient data" instead of the letter. */
  insufficient: boolean; coverage: number; }
/** Minimum factors with real data before a grade means anything. */
export const MIN_FACTORS = 3;
export interface ConfluenceInput { price?: number | null; vwap?: number | null; orbHigh?: number | null; orbLow?: number | null; ema9?: number | null; ema20?: number | null; rvol?: number | null; vix?: number | null; newsScore?: number | null; }

const ok = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v);
/** Prices and levels must be positive; 0 is a missing quote, not a crash. */
const pos = (v: unknown): v is number => ok(v) && v > 0;
const f = (id: string, label: string, maxPoints: number, points: number, status: ConfluenceFactor["status"], detail: string): ConfluenceFactor =>
  ({ id, label, maxPoints, points: Math.round(Math.max(0, Math.min(maxPoints, points))), status, detail });

export const gradeFor = (s: number): ConfluenceResult["grade"] => (s >= 90 ? "A+" : s >= 80 ? "A" : s >= 70 ? "B+" : s >= 60 ? "B" : "C");

export function computeConfluence(input: ConfluenceInput): ConfluenceResult {
  const { price, vwap, orbHigh, orbLow, ema9, ema20, rvol, vix, newsScore } = input ?? {};
  const factors: ConfluenceFactor[] = [];

  // VWAP side (20): directional; full points once >= 0.1% away.
  if (pos(price) && pos(vwap)) {
    const d = ((price - vwap) / vwap) * 100;
    const st = d > 0.02 ? "bullish" : d < -0.02 ? "bearish" : "neutral";
    factors.push(f("vwap", "VWAP Side", 20, st === "neutral" ? 6 : 12 + Math.min(8, (Math.abs(d) / 0.1) * 8), st, `${st === "bullish" ? "Above" : st === "bearish" ? "Below" : "At"} VWAP (${d.toFixed(2)}%)`));
  } else factors.push(f("vwap", "VWAP Side", 20, 0, "neutral", "VWAP unavailable"));

  // ORB (20): breakout = full, inside range = partial.
  if (pos(price) && pos(orbHigh) && pos(orbLow) && orbHigh > orbLow) {
    if (price > orbHigh) factors.push(f("orb", "ORB Status", 20, 20, "bullish", `Broke above ORB high ${orbHigh}`));
    else if (price < orbLow) factors.push(f("orb", "ORB Status", 20, 20, "bearish", `Broke below ORB low ${orbLow}`));
    else factors.push(f("orb", "ORB Status", 20, 6, "neutral", `Inside opening range ${orbLow}–${orbHigh}`));
  } else factors.push(f("orb", "ORB Status", 20, 0, "neutral", "Opening range unavailable"));

  // EMA trend (20): 9 vs 20 alignment, bonus when price agrees.
  if (pos(price) && pos(ema9) && pos(ema20)) {
    const up = ema9 > ema20, dn = ema9 < ema20;
    const agrees = ((up && price >= ema9) || (dn && price <= ema9));
    factors.push(up || dn
      ? f("ema", "9/20 EMA Trend", 20, agrees ? 20 : 12, up ? "bullish" : "bearish", `9 EMA ${up ? "above" : "below"} 20 EMA${agrees ? ", price aligned" : ""}`)
      : f("ema", "9/20 EMA Trend", 20, 5, "neutral", "EMAs flat"));
  } else factors.push(f("ema", "9/20 EMA Trend", 20, 0, "neutral", "EMAs unavailable"));

  // RVOL (15): non-directional participation.
  if (pos(rvol)) {
    const pts = rvol >= 2 ? 15 : rvol >= 1.5 ? 12 : rvol >= 1.2 ? 9 : rvol >= 1 ? 6 : rvol >= 0.8 ? 3 : 0;
    factors.push(f("rvol", "RVOL Strength", 15, pts, "neutral", `RVOL ${rvol.toFixed(2)}x`));
  } else factors.push(f("rvol", "RVOL Strength", 15, 0, "neutral", "RVOL unavailable"));

  // VIX regime (15): calm-to-moderate best; spikes penalized and lean bearish.
  if (ok(vix) && vix > 0) {
    const pts = vix < 13 ? 10 : vix <= 20 ? 15 : vix <= 25 ? 9 : vix <= 30 ? 4 : 0;
    factors.push(f("vix", "VIX Regime", 15, pts, vix > 25 ? "bearish" : "neutral", `VIX ${vix.toFixed(1)} (${vix < 13 ? "very calm" : vix <= 20 ? "normal" : vix <= 25 ? "elevated" : "stressed"})`));
  } else factors.push(f("vix", "VIX Regime", 15, 0, "neutral", "VIX unavailable"));

  // News (10): |score| strength, sign = direction.
  if (ok(newsScore)) {
    const s = Math.max(-1, Math.min(1, newsScore));
    const st = s >= 0.2 ? "bullish" : s <= -0.2 ? "bearish" : "neutral";
    factors.push(f("news", "Breaking News Sentiment", 10, st === "neutral" ? 3 : Math.abs(s) * 10, st, `News score ${s.toFixed(2)}`));
  } else factors.push(f("news", "Breaking News Sentiment", 10, 0, "neutral", "No scored news"));

  // Directional conflict: halve points of factors opposing the majority bias.
  const w = (st: string) => factors.filter((x) => x.status === st).reduce((a, x) => a + x.maxPoints, 0);
  const bull = w("bullish"), bear = w("bearish");
  const bias: ConfluenceResult["bias"] = bull > bear ? "bullish" : bear > bull ? "bearish" : "neutral";
  if (bias !== "neutral") for (const x of factors) if (x.status !== bias && x.status !== "neutral") x.points = Math.round(x.points / 2);
  const score = Math.max(0, Math.min(100, factors.reduce((a, x) => a + x.points, 0)));
  const grade = gradeFor(score);
  const aligned = factors.filter((x) => x.status === bias && bias !== "neutral").map((x) => x.label);
  const coverage = factors.filter((x) => !/unavailable|No scored news/.test(x.detail)).length, insufficient = coverage < MIN_FACTORS || !pos(price);
  const summary = insufficient ? `Insufficient data (${coverage}/${factors.length} factors)` : `${grade} ${bias} setup (${score}/100)` + (aligned.length ? ` · aligned: ${aligned.join(", ")}` : "");
  return { score, grade, bias, summary, factors, insufficient, coverage };
}
