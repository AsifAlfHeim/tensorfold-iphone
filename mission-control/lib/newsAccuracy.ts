/** Round 5: news prediction accuracy (did price move the predicted direction 15m / 60m after alert?). */
export type NewsOutcome = "hit" | "miss" | "pending";
export const NEUTRAL_THRESHOLD_PCT = 0.05;
export const WINDOWS = { "15m": 15, "60m": 60 } as const;
export type AccuracyWindow = keyof typeof WINDOWS;
type O = Record<string, any>;
const r4 = (x: number) => Math.round(x * 10000) / 10000;
const n = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));

/** Predicted direction: sign of predicted_move_pct, else sign of score (|score| < 0.1 => neutral). */
export function predictedDirection(predictedMovePct: number | null | undefined, score: number | null | undefined): 1 | -1 | 0 {
  const p = n(predictedMovePct), s = n(score);
  if (p !== null && Math.abs(p) >= NEUTRAL_THRESHOLD_PCT) return p > 0 ? 1 : -1;
  if (s !== null && Math.abs(s) >= 0.1) return s > 0 ? 1 : -1;
  return 0;
}

/** Directional hit when actual move agrees with predicted direction beyond 0.05%; neutral hit when |move| < 0.05%. */
export function evaluateNewsOutcome(predictedMovePct: number | null | undefined, score: number | null | undefined, priceAtAlert: number | null | undefined, actualPrice: number | null | undefined): { movePct: number | null; outcome: NewsOutcome } {
  const a = n(priceAtAlert), b = n(actualPrice);
  if (a === null || b === null || a <= 0 || b <= 0) return { movePct: null, outcome: "pending" };
  const movePct = r4(((b - a) / a) * 100);
  const dir = predictedDirection(predictedMovePct, score);
  const flat = Math.abs(movePct) < NEUTRAL_THRESHOLD_PCT;
  if (dir === 0) return { movePct, outcome: flat ? "hit" : "miss" };
  if (flat) return { movePct, outcome: "miss" };
  return { movePct, outcome: Math.sign(movePct) === dir ? "hit" : "miss" };
}

export type AccuracySummary = { total_scored: number; evaluated_15m: number; hits_15m: number; hit_rate_15m: number | null; evaluated_60m: number; hits_60m: number; hit_rate_60m: number | null };

export function summarizeAccuracy(rows: O[]): AccuracySummary {
  let total = 0, e15 = 0, h15 = 0, e60 = 0, h60 = 0;
  for (const r of rows ?? []) {
    if (n(r?.score) !== null || n(r?.predicted_move_pct) !== null) total++;
    if (r?.outcome_15m === "hit" || r?.outcome_15m === "miss") { e15++; if (r.outcome_15m === "hit") h15++; }
    if (r?.outcome_60m === "hit" || r?.outcome_60m === "miss") { e60++; if (r.outcome_60m === "hit") h60++; }
  }
  const rate = (h: number, e: number) => (e ? Math.round((h / e) * 10000) / 100 : null);
  return { total_scored: total, evaluated_15m: e15, hits_15m: h15, hit_rate_15m: rate(h15, e15), evaluated_60m: e60, hits_60m: h60, hit_rate_60m: rate(h60, e60) };
}

/** Which windows are due (elapsed since published_at and not yet evaluated). */
export function dueWindows(r: O, now = Date.now()): AccuracyWindow[] {
  const pub = Date.parse(String(r?.published_at ?? ""));
  if (!Number.isFinite(pub) || !r?.symbol) return [];
  return (Object.keys(WINDOWS) as AccuracyWindow[]).filter((w) => !r[`evaluated_${w}_at`] && now - pub >= WINDOWS[w] * 60_000);
}
