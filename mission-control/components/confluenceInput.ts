import type { ConfluenceInput } from "@/lib/confluence";
import type { Row } from "./format";

const f = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));

/** Build a ConfluenceInput from a market_snapshots row (+ optional focus levels / news score / VIX). */
export function confluenceInputFrom(snap: Row | null | undefined, extra: { price?: number | null; vwap?: number | null; orbHigh?: number | null; orbLow?: number | null; vix?: number | null; newsScore?: number | null } = {}): ConfluenceInput {
  const s = snap ?? {};
  return {
    price: extra.price ?? f(s.price), vwap: f(s.vwap) ?? extra.vwap ?? null,
    orbHigh: f(s.orb_high) ?? extra.orbHigh ?? null, orbLow: f(s.orb_low) ?? extra.orbLow ?? null,
    ema9: f(s.ema9), ema20: f(s.ema20), rvol: f(s.rvol), vix: extra.vix ?? null, newsScore: extra.newsScore ?? null,
  };
}

/** Newest scored headline per symbol. */
export function newsScoreMap(catalysts: Row[]): Map<string, number> {
  const m = new Map<string, number>();
  for (const c of catalysts) { const sym = c.symbol ? String(c.symbol).toUpperCase() : null; const sc = f(c.score); if (sym && sc !== null && !m.has(sym)) m.set(sym, sc); }
  return m;
}
