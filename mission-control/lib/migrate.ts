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
export const _resetMigrations = () => memo.clear();
