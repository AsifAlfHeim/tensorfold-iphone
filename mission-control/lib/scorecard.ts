import { sql } from "./db";
import { isVixStrategy } from "./queries";

/** Strategy Scorecard + Live Playbook vs Parked Shadow comparison. Built only from recorded rows; never fabricates trades. */
type Row = Record<string, any>;
const r2 = (x: number) => Math.round(x * 100) / 100;
const fn = (v: unknown) => (v === null || v === undefined || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));
const iso = (v: unknown) => { if (!v) return null; const d = new Date(v as string); return Number.isFinite(d.getTime()) ? d.toISOString() : null; };

export type ScorecardRow = {
  strategyId: string; name: string; category: string; rating: number | null; weightPct: number | null; status: string;
  tradeCount: number; wins: number; losses: number; winRate: number | null; profitFactor: number | null;
  avgWin: number | null; avgLoss: number | null; totalPnl: number;
};
export type CurvePoint = { t: string; equity: number; normalizedPct: number };

export function tradeStats(pnls: number[]) {
  const wins = pnls.filter((p) => p > 0), losses = pnls.filter((p) => p < 0);
  const gw = wins.reduce((s, p) => s + p, 0), gl = -losses.reduce((s, p) => s + p, 0);
  const n = pnls.length;
  return {
    tradeCount: n, wins: wins.length, losses: losses.length,
    winRate: n ? r2((wins.length / n) * 100) : null,
    profitFactor: !n ? null : gl > 0 ? r2(gw / gl) : null,
    avgWin: wins.length ? r2(gw / wins.length) : null,
    avgLoss: losses.length ? r2(-gl / losses.length) : null,
    totalPnl: n ? r2(pnls.reduce((s, p) => s + p, 0)) : 0,
  };
}

const categoryOf = (name: string, notes?: string | null) => {
  const s = `${name} ${notes ?? ""}`.toLowerCase();
  if (/condor|credit|spread|put|call|option|0dte/.test(s)) return "Options";
  if (/orb|opening range|breakout/.test(s)) return "Breakout";
  if (/vwap|reclaim|mean/.test(s)) return "Mean Reversion";
  if (/ema|trend|momentum/.test(s)) return "Trend";
  return "Playbook";
};
const closedPnls = (trades: Row[]) => trades.filter((t) => t.closed_at && fn(t.pnl) !== null).map((t) => fn(t.pnl) as number);

/** Per-strategy rows for live playbook strategies (portfolio_strategies + portfolio_trades). */
export function buildScorecardRows(strategies: Row[], trades: Row[]): ScorecardRow[] {
  const rows: ScorecardRow[] = strategies.map((s) => {
    const name = String(s.name);
    const st = tradeStats(closedPnls(trades.filter((t) => String(t.strategy ?? "") === name)));
    return { strategyId: name, name, category: categoryOf(name, s.notes), rating: fn(s.rating), weightPct: fn(s.weight_pct),
      status: s.active === false ? "inactive" : "active", ...st };
  });
  // Trades tagged with a strategy that is not in portfolio_strategies still count (real trades only).
  const known = new Set(rows.map((r) => r.name));
  const orphan = new Map<string, Row[]>();
  for (const t of trades) { const k = String(t.strategy ?? "Unlabeled"); if (!known.has(k)) orphan.set(k, [...(orphan.get(k) ?? []), t]); }
  for (const [k, ts] of orphan) {
    const st = tradeStats(closedPnls(ts));
    if (st.tradeCount) rows.push({ strategyId: k, name: k, category: categoryOf(k), rating: null, weightPct: null, status: "unlisted", ...st });
  }
  return rows;
}

/** Live equity series from portfolio_history, normalized to the first point. */
export function liveCurve(history: Row[]): CurvePoint[] {
  const pts = history.map((h) => ({ t: iso(h.recorded_at), equity: fn(h.total_equity) })).filter((p): p is { t: string; equity: number } => !!p.t && p.equity !== null)
    .sort((a, b) => a.t.localeCompare(b.t));
  const base = pts[0]?.equity ?? 0;
  return pts.map((p) => ({ t: p.t, equity: r2(p.equity), normalizedPct: base ? r2(((p.equity - base) / base) * 100) : 0 }));
}

/** Shadow cumulative P&L curve (SPY & QQQ only) applied to a base equity so $ and % align with live. */
export function shadowCurve(shadowTrades: Row[], baseEquity: number, symbol?: "SPY" | "QQQ"): CurvePoint[] {
  const rows = shadowTrades.filter((t) => t.closed_at && fn(t.pnl) !== null && !isVixStrategy(t.strategy_id))
    .filter((t) => { const s = String(t.symbol ?? "").toUpperCase(); return symbol ? s === symbol : s === "SPY" || s === "QQQ"; })
    .map((t) => ({ t: iso(t.closed_at) as string, pnl: fn(t.pnl) as number })).filter((x) => x.t).sort((a, b) => a.t.localeCompare(b.t));
  let cum = 0;
  return rows.map((x) => { cum += x.pnl; const eq = baseEquity + cum; return { t: x.t, equity: r2(eq), normalizedPct: baseEquity ? r2((cum / baseEquity) * 100) : 0 }; });
}

/** Aligns series on a shared sorted timestamp axis with step-forward fill (null before a series starts). */
export function alignSeries(series: Record<string, CurvePoint[]>) {
  const keys = Object.keys(series);
  const times = [...new Set(keys.flatMap((k) => series[k].map((p) => p.t)))].sort();
  const idx: Record<string, number> = Object.fromEntries(keys.map((k) => [k, -1]));
  return times.map((t) => {
    const row: Row = { t };
    for (const k of keys) {
      const s = series[k];
      while (idx[k] + 1 < s.length && s[idx[k] + 1].t <= t) idx[k]++;
      const p = idx[k] >= 0 ? s[idx[k]] : null;
      row[k] = p ? { equity: p.equity, normalizedPct: p.normalizedPct } : null;
    }
    return row as { t: string } & Record<string, { equity: number; normalizedPct: number } | null>;
  });
}

export function buildScorecard(input: { strategies: Row[]; trades: Row[]; history: Row[]; shadowTrades: Row[]; shadowBoard: Row[] }) {
  const rows = buildScorecardRows(input.strategies, input.trades);
  const live = liveCurve(input.history);
  const base = live[0]?.equity ?? 0;
  const spy = shadowCurve(input.shadowTrades, base, "SPY"), qqq = shadowCurve(input.shadowTrades, base, "QQQ");
  const all = tradeStats(closedPnls(input.trades));
  const shadowAll = tradeStats(input.shadowTrades.filter((t) => !isVixStrategy(t.strategy_id) && ["SPY", "QQQ"].includes(String(t.symbol ?? "").toUpperCase())).filter((t) => t.closed_at && fn(t.pnl) !== null).map((t) => fn(t.pnl) as number));
  return {
    generated_at: new Date().toISOString(),
    rows,
    totals: { live: all, shadow: shadowAll },
    shadow: input.shadowBoard.filter((r) => !isVixStrategy(r.id)).map((r) => ({ id: r.id, name: r.name, parked: r.parked !== false,
      trades: Number(r.trades ?? 0), pnl: Number(r.pnl ?? 0), winRate: Number(r.trades ?? 0) ? r2(Number(r.win_rate ?? 0) * 100) : null })),
    comparison: {
      baseEquity: base || null,
      series: { live, shadowSpy: spy, shadowQqq: qqq },
      aligned: alignSeries({ live, shadowSpy: spy, shadowQqq: qqq }),
    },
  };
}

export async function loadScorecard() {
  const db = sql();
  const [strategies, trades, history, shadowTrades, shadowBoard] = (await Promise.all([
    db`SELECT * FROM portfolio_strategies ORDER BY weight_pct DESC NULLS LAST, name`,
    db`SELECT id, symbol, strategy, pnl, outcome, opened_at, closed_at FROM portfolio_trades ORDER BY COALESCE(closed_at, opened_at, updated_at) ASC LIMIT 2000`,
    db`SELECT recorded_at, total_equity FROM portfolio_history ORDER BY recorded_at ASC LIMIT 5000`,
    db`SELECT strategy_id, symbol, pnl, closed_at FROM shadow_trades WHERE closed_at IS NOT NULL AND UPPER(symbol) IN ('SPY','QQQ') ORDER BY closed_at ASC LIMIT 5000`,
    db`SELECT s.id, s.name, s.parked,
      COUNT(t.id) FILTER (WHERE t.closed_at IS NOT NULL)::int AS trades, COALESCE(SUM(t.pnl), 0)::float AS pnl,
      COALESCE(AVG((t.pnl > 0)::int) FILTER (WHERE t.closed_at IS NOT NULL), 0)::float AS win_rate
      FROM shadow_strategies s LEFT JOIN shadow_trades t ON t.strategy_id = s.id AND UPPER(t.symbol) <> 'VIX'
      WHERE LOWER(s.id) NOT LIKE '%:vix' GROUP BY s.id ORDER BY pnl DESC LIMIT 20`,
  ])) as Row[][];
  return buildScorecard({ strategies: strategies ?? [], trades: trades ?? [], history: history ?? [], shadowTrades: shadowTrades ?? [], shadowBoard: shadowBoard ?? [] });
}
