import { sql } from "./db";

/** Idempotent, memoized DDL helpers. No-op when the client lacks `.query` (e.g. mocked in unit tests). */
type Runner = { query?: (text: string) => Promise<unknown> };

export const TELEMETRY_DDL = [
  "ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS uptime_seconds BIGINT",
  "ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS power_state TEXT",
  "ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS battery_pct REAL",
  "ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS ram_used_gb REAL",
  "ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS ram_total_gb REAL",
];

export const PORTFOLIO_DDL = [
  `CREATE TABLE IF NOT EXISTS portfolio_snapshots (
    id BIGSERIAL PRIMARY KEY, account_mask TEXT NOT NULL,
    total_equity NUMERIC(14,2) NOT NULL, cash NUMERIC(14,2) NOT NULL, buying_power NUMERIC(14,2) NOT NULL,
    day_realized_pnl NUMERIC(14,2) NOT NULL DEFAULT 0, day_unrealized_pnl NUMERIC(14,2) NOT NULL DEFAULT 0,
    open_positions_count INT NOT NULL DEFAULT 0, daily_trades_count INT NOT NULL DEFAULT 0,
    daily_trades_limit INT NOT NULL DEFAULT 2, max_risk_per_trade_pct REAL NOT NULL DEFAULT 25,
    daily_loss_cap_pct REAL NOT NULL DEFAULT 24, meta JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS portfolio_trades (
    id TEXT PRIMARY KEY, symbol TEXT NOT NULL, strategy TEXT, day_type TEXT, side TEXT,
    qty NUMERIC(18,6), entry_price NUMERIC(14,4), exit_price NUMERIC(14,4), pnl NUMERIC(14,2),
    outcome TEXT CHECK (outcome IN ('win','loss','breakeven','open')), notes TEXT,
    opened_at TIMESTAMPTZ, closed_at TIMESTAMPTZ, updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS portfolio_strategies (
    name TEXT PRIMARY KEY, rating SMALLINT CHECK (rating BETWEEN 1 AND 5), weight_pct REAL,
    active BOOLEAN NOT NULL DEFAULT TRUE, notes TEXT, updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
];

export const FOCUS_DDL = [
  `CREATE TABLE IF NOT EXISTS focus_items (
    symbol TEXT NOT NULL, source TEXT NOT NULL CHECK (source IN ('watcher','brokerage_manager')),
    price DOUBLE PRECISION, change_pct DOUBLE PRECISION, catalyst TEXT NOT NULL DEFAULT '',
    predicted_direction TEXT NOT NULL DEFAULT 'neutral' CHECK (predicted_direction IN ('bullish','bearish','neutral','volatile')),
    confidence DOUBLE PRECISION, day_type_fit TEXT NOT NULL DEFAULT 'Mixed' CHECK (day_type_fit IN ('Calm/Range','Trend/Catalyst','Mixed')),
    levels JSONB NOT NULL DEFAULT '{}'::jsonb, playbook_strategy TEXT NOT NULL DEFAULT '', notes TEXT NOT NULL DEFAULT '',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(), PRIMARY KEY (symbol, source))`,
];

/** Shadow strategies run on SPY/QQQ only; prune legacy VIX rows (idempotent). */
export const SHADOW_CLEANUP_DDL = [
  "DELETE FROM shadow_trades WHERE UPPER(symbol) = 'VIX' OR LOWER(strategy_id) LIKE '%:vix'",
  "DELETE FROM shadow_strategies WHERE LOWER(id) LIKE '%:vix'",
];

export const MARKET_DDL = [
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_change NUMERIC(14,4)",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_change_pct REAL",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_high NUMERIC(14,4)",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_low NUMERIC(14,4)",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS volume BIGINT",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS rsi_14 REAL",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS macd JSONB",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS trend_strength REAL",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS key_levels JSONB",
];

export const WATCHLIST_DDL = [
  `CREATE TABLE IF NOT EXISTS watchlist_symbols (
    symbol TEXT PRIMARY KEY, core BOOLEAN NOT NULL DEFAULT FALSE, added_by TEXT NOT NULL DEFAULT 'user',
    notes TEXT, added_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `INSERT INTO watchlist_symbols (symbol, core, added_by) VALUES ('SPY', TRUE, 'system'), ('QQQ', TRUE, 'system'), ('VIX', TRUE, 'system')
    ON CONFLICT (symbol) DO UPDATE SET core = TRUE`,
];

export const POSITIONS_DDL = [
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS instrument_type TEXT NOT NULL DEFAULT 'equity'",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS underlying TEXT",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS strategy_name TEXT",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS legs JSONB NOT NULL DEFAULT '[]'::jsonb",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS net_debit_credit NUMERIC(14,4)",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS net_type TEXT",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS live_pnl NUMERIC(14,4)",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS dte INTEGER",
];

const memo = new Map<string, Promise<boolean>>();

function run(key: string, ddl: string[]): Promise<boolean> {
  const hit = memo.get(key);
  if (hit) return hit;
  const p = (async () => {
    let db: Runner;
    try { db = sql() as unknown as Runner; } catch { return false; }
    if (typeof db?.query !== "function") return false;
    for (const s of ddl) await db.query(s);
    return true;
  })().catch((e) => {
    memo.delete(key); // retry next request
    console.error(`[migrate:${key}]`, e instanceof Error ? e.message : e);
    return false;
  });
  memo.set(key, p);
  return p;
}

export const ensureTelemetrySchema = () => run("telemetry", TELEMETRY_DDL);
export const ensurePortfolioSchema = () => run("portfolio", PORTFOLIO_DDL);
export const ensureFocusSchema = () => run("focus", FOCUS_DDL);
export const ensureShadowClean = () => run("shadow-vix", SHADOW_CLEANUP_DDL);
export const ensureMarketSchema = () => run("market", MARKET_DDL);
export const ensureWatchlistSchema = () => run("watchlist", WATCHLIST_DDL);
export const ensurePositionsSchema = () => run("positions", POSITIONS_DDL);
export const _resetMigrations = () => memo.clear();
