import { sql } from "./db";
import { leaderboardQuery } from "./queries";
import { normalizeOpenPosition, normalizePositionRow } from "./options";
import { withUnderlyingQuotes } from "./underlyingPrice";
import { loadDecisions, normalizeTriggers } from "./decisions";
import { buildPredictionScorecard, computeGrokBotPnL, computeRiskMeters, type Account, type GrokBotAggregate } from "./portfolio";

type Row = Record<string, any>;
const f = (v: unknown) => (v === null || v === undefined ? null : Number(v));

export function toAccount(r: Row): Account {
  return {
    account_mask: String(r.account_mask), total_equity: Number(r.total_equity), cash: Number(r.cash),
    buying_power: Number(r.buying_power), day_realized_pnl: Number(r.day_realized_pnl ?? 0),
    day_unrealized_pnl: Number(r.day_unrealized_pnl ?? 0), open_positions_count: Number(r.open_positions_count ?? 0),
    daily_trades_count: Number(r.daily_trades_count ?? 0), daily_trades_limit: Number(r.daily_trades_limit ?? 2),
    max_risk_per_trade_pct: Number(r.max_risk_per_trade_pct ?? 25), daily_loss_cap_pct: Number(r.daily_loss_cap_pct ?? 25),
    updated_at: r.updated_at ? new Date(r.updated_at).toISOString() : null,
  };
}

const safeJson = (s: string): Row => { try { const v = JSON.parse(s); return v && typeof v === "object" ? v : {}; } catch { return {}; } };

/** Full portfolio view. Unsynced => account/risk are null (never placeholder numbers). */
export function parseThought(v: unknown): Row | null {
  const o = typeof v === "string" ? safeJson(v) : v && typeof v === "object" && !Array.isArray(v) ? (v as Row) : null;
  if (!o || !Object.keys(o).length) return null;
  return o.technical_triggers !== undefined ? { ...o, technical_triggers: normalizeTriggers(o.technical_triggers) } : o;
}

export async function loadPortfolio(opts: { decisions?: boolean } = {}) {
  const db = sql();
  const [snaps, trades, strategies, board, catalysts, market] = (await Promise.all([
    db`SELECT * FROM portfolio_snapshots ORDER BY updated_at DESC, id DESC LIMIT 1`,
    db`SELECT * FROM portfolio_trades ORDER BY COALESCE(closed_at, opened_at, updated_at) DESC LIMIT 100`,
    db`SELECT * FROM portfolio_strategies ORDER BY weight_pct DESC NULLS LAST, name`,
    leaderboardQuery(),
    db`SELECT * FROM news_catalysts WHERE predicted_move_pct IS NOT NULL ORDER BY published_at DESC LIMIT 25`,
    db`SELECT * FROM market_snapshots`,
  ])) as Row[][];
  const snap = snaps?.[0];
  const meta = snap?.meta && typeof snap.meta === "object" ? snap.meta : typeof snap?.meta === "string" ? safeJson(snap.meta) : {};
  const missing = Array.isArray(meta?.missing_risk_fields) ? meta.missing_risk_fields.map(String) : [];
  const account = snap ? { ...toAccount(snap), ...(missing.length ? { missing_risk_fields: missing } : {}) } : null;
  // A stored position that fails validation is still real exposure: keep it, flagged, so the account never looks flat.
  const invalid_positions: { index: number; symbol: string | null; reason: string }[] = [];
  const parsed = (Array.isArray(meta?.open_positions) ? meta.open_positions : []).flatMap((p: unknown, i: number): Record<string, unknown>[] => {
    const v = normalizeOpenPosition(p, i);
    if (typeof v !== "string") return [v];
    const raw = p && typeof p === "object" && !Array.isArray(p) ? (p as Record<string, unknown>) : null;
    invalid_positions.push({ index: i, symbol: raw?.symbol ? String(raw.symbol) : null, reason: v });
    return raw ? [{ ...normalizePositionRow(raw), data_error: v }] : [];
  });
  // Quote every open underlying, including position_monitors rows (e.g. SOXL) that are not in the portfolio snapshot's open_positions.
  const monitors = (await db`SELECT symbol, underlying, instrument_type, status FROM position_monitors WHERE status = 'open'`.catch(() => [])) as Row[];
  const { positions: open_positions, underlying_quotes } = await withUnderlyingQuotes(parsed, { extra: (monitors ?? []).map((r) => normalizePositionRow(r)) });
  const tradeRows: Row[] = (trades ?? []).map((t) => ({
    ...t, qty: f(t.qty), entry_price: f(t.entry_price), exit_price: f(t.exit_price), pnl: f(t.pnl),
    thought_process: parseThought(t.thought_process),
  }));
  // Cumulative over the whole table (not the 100-row page); same closed-trade predicate as isClosedTrade.
  const aggRows = (await db`SELECT
      COUNT(*) FILTER (WHERE pnl IS NOT NULL AND outcome IS DISTINCT FROM 'open' AND (closed_at IS NOT NULL OR outcome IN ('win', 'loss', 'breakeven') OR exit_price IS NOT NULL))::int AS closed_trades_count,
      COALESCE(SUM(pnl) FILTER (WHERE pnl IS NOT NULL AND outcome IS DISTINCT FROM 'open' AND (closed_at IS NOT NULL OR outcome IN ('win', 'loss', 'breakeven') OR exit_price IS NOT NULL)), 0)::float8 AS realized_pnl,
      COUNT(*) FILTER (WHERE pnl IS NOT NULL AND outcome IS DISTINCT FROM 'open' AND (closed_at IS NOT NULL OR outcome IN ('win', 'loss', 'breakeven') OR exit_price IS NOT NULL) AND pnl > 0)::int AS wins,
      COUNT(*) FILTER (WHERE pnl IS NOT NULL AND outcome IS DISTINCT FROM 'open' AND (closed_at IS NOT NULL OR outcome IN ('win', 'loss', 'breakeven') OR exit_price IS NOT NULL) AND pnl < 0)::int AS losses
    FROM portfolio_trades`.catch(() => [])) as Row[];
  const a0 = aggRows?.[0];
  const aggregate: GrokBotAggregate | null = a0 && a0.closed_trades_count !== undefined
    ? { closed_trades_count: Number(a0.closed_trades_count), realized_pnl: Number(a0.realized_pnl ?? 0), wins: Number(a0.wins ?? 0), losses: Number(a0.losses ?? 0) }
    : null;
  const grok_bot_pnl = computeGrokBotPnL({ aggregate, trades: tradeRows, open_positions: open_positions as Row[], account });
  const decisions = opts.decisions ? (await loadDecisions({ limit: 30 }).catch(() => null))?.decisions ?? [] : undefined;
  const closed = tradeRows.filter((t) => t.closed_at && t.pnl !== null);
  const realClosed = Math.round(closed.reduce((s, t) => s + (t.pnl as number), 0) * 100) / 100;
  const wins = closed.filter((t) => (t.pnl as number) > 0).length;
  const shadow = (board ?? []) as Row[];
  const shadowPnl = Math.round(shadow.reduce((s, x) => s + Number(x.pnl ?? 0), 0) * 100) / 100;
  const shadowTrades = shadow.reduce((s, x) => s + Number(x.trades ?? 0), 0);
  const bySym = Object.fromEntries((market ?? []).map((m) => [m.symbol, m]));
  return {
    synced: !!account,
    account,
    risk: account ? computeRiskMeters(account) : null,
    open_positions,
    underlying_quotes,
    invalid_positions,
    trades: tradeRows,
    strategies: (strategies ?? []).map((s) => ({ ...s, rating: f(s.rating), weight_pct: f(s.weight_pct) })),
    real_vs_shadow: {
      real: {
        closed_trades: closed.length, closed_pnl: realClosed,
        win_rate_pct: closed.length ? Math.round((wins / closed.length) * 10000) / 100 : null,
        day_realized_pnl: account ? account.day_realized_pnl : null,
        day_unrealized_pnl: account ? account.day_unrealized_pnl : null,
      },
      shadow: {
        strategies: shadow.length, closed_trades: shadowTrades, total_pnl: shadowPnl,
        leaderboard: shadow.map((x) => ({ id: x.id, name: x.name, trades: Number(x.trades ?? 0), pnl: Number(x.pnl ?? 0), win_rate: Number(x.win_rate ?? 0) })),
      },
      delta_pnl: Math.round((realClosed - shadowPnl) * 100) / 100,
    },
    grok_bot_pnl,
    prediction_scorecard: buildPredictionScorecard(catalysts ?? [], bySym),
    ...(decisions ? { decisions } : {}),
  };
}
