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
  "ALTER TABLE portfolio_trades ADD COLUMN IF NOT EXISTS thought_process JSONB",
];

export const MARKET_BARS_DDL = [
  `CREATE TABLE IF NOT EXISTS market_bars (
    id BIGSERIAL PRIMARY KEY, symbol TEXT NOT NULL, timeframe TEXT NOT NULL DEFAULT '5m', ts TIMESTAMPTZ NOT NULL,
    open NUMERIC(14,4) NOT NULL, high NUMERIC(14,4) NOT NULL, low NUMERIC(14,4) NOT NULL, close NUMERIC(14,4) NOT NULL,
    volume NUMERIC(18,2) NOT NULL DEFAULT 0, vwap NUMERIC(14,4), ema9 NUMERIC(14,4), ema20 NUMERIC(14,4), rsi14 NUMERIC(8,2),
    UNIQUE (symbol, timeframe, ts))`,
];

export const PORTFOLIO_HISTORY_DDL = [
  `CREATE TABLE IF NOT EXISTS portfolio_history (
    id BIGSERIAL PRIMARY KEY, recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), account_mask TEXT NOT NULL,
    total_equity NUMERIC(14,2) NOT NULL, cash NUMERIC(14,2) NOT NULL DEFAULT 0, buying_power NUMERIC(14,2) NOT NULL DEFAULT 0,
    day_pnl NUMERIC(14,2) NOT NULL DEFAULT 0, total_pnl NUMERIC(14,2) NOT NULL DEFAULT 0)`,
  "CREATE INDEX IF NOT EXISTS portfolio_history_recorded_idx ON portfolio_history(recorded_at)",
];

export const DECISIONS_DDL = [
  `CREATE TABLE IF NOT EXISTS trade_decisions (
    id TEXT PRIMARY KEY, timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(), symbol TEXT NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('enter','trim','exit','skip')), day_type TEXT, strategy TEXT, catalyst_summary TEXT,
    technical_triggers JSONB NOT NULL DEFAULT '[]'::jsonb, risk_math JSONB NOT NULL DEFAULT '{}'::jsonb,
    rationale TEXT NOT NULL, post_trade_lesson TEXT, position_id TEXT, trade_id TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW())`,
  "CREATE INDEX IF NOT EXISTS trade_decisions_ts_idx ON trade_decisions(timestamp DESC)",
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
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS thought_process JSONB",
];

/** Round 4 house-money columns (non-destructive; run together with POSITIONS_DDL). */
export const HOUSE_MONEY_DDL = [
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS scaled_out BOOLEAN DEFAULT FALSE",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS initial_cost_recovered BOOLEAN DEFAULT FALSE",
  "ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS contracts_trimmed INTEGER",
];

/** Audit fixes, Dec 2026: additive columns for position IV and quote provenance. */
export const POSITION_IV_DDL = ["ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS iv DOUBLE PRECISION"];
export const QUOTE_TIME_DDL = [
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS quote_as_of TIMESTAMPTZ",
  "ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS session_date DATE",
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
export const ensureMarketSchema = () => run("market", [...MARKET_DDL, ...QUOTE_TIME_DDL]);
export const ensureWatchlistSchema = () => run("watchlist", WATCHLIST_DDL);
export const ensurePositionsSchema = () => run("positions", [...POSITIONS_DDL, ...HOUSE_MONEY_DDL, ...POSITION_IV_DDL]);
export const ensureMarketBarsSchema = () => run("market-bars", MARKET_BARS_DDL);
export const ensurePortfolioHistorySchema = () => run("portfolio-history", PORTFOLIO_HISTORY_DDL);
export const ensureDecisionsSchema = () => run("decisions", DECISIONS_DDL);
export const _resetMigrations = () => memo.clear();

export const DAILY_BRIEFS_DDL = [
  `CREATE TABLE IF NOT EXISTS daily_briefs (
    id BIGSERIAL PRIMARY KEY, brief_date DATE NOT NULL,
    type TEXT NOT NULL CHECK (type IN ('pre_market', 'post_close')), title TEXT NOT NULL, regime TEXT,
    summary TEXT NOT NULL DEFAULT '', bullets JSONB NOT NULL DEFAULT '[]'::jsonb,
    focus_symbols JSONB NOT NULL DEFAULT '[]'::jsonb, metrics JSONB NOT NULL DEFAULT '{}'::jsonb,
    lessons JSONB NOT NULL DEFAULT '[]'::jsonb, source TEXT NOT NULL DEFAULT 'brokerage_manager',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (brief_date, type))`,
];

export const DAILY_CONTROL_DDL = [
  `CREATE TABLE IF NOT EXISTS daily_control (
    trading_date DATE PRIMARY KEY, paused_new_entries BOOLEAN NOT NULL DEFAULT FALSE,
    risk_preference TEXT NOT NULL DEFAULT 'standard' CHECK (risk_preference IN ('conservative', 'standard', 'aggressive')),
    note TEXT, reroll_requested_at TIMESTAMPTZ, reroll_acknowledged_at TIMESTAMPTZ, updated_by TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
];

export const ensureBriefsSchema = () => run("briefs", DAILY_BRIEFS_DDL);
export const ensureControlSchema = () => run("control", DAILY_CONTROL_DDL);

export const MARKET_INTERNALS_DDL = [
  `CREATE TABLE IF NOT EXISTS market_internals (
    symbol TEXT PRIMARY KEY, label TEXT NOT NULL, grp TEXT NOT NULL, price DOUBLE PRECISION, change DOUBLE PRECISION,
    change_pct DOUBLE PRECISION, updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
];

export const PRICE_ALERTS_DDL = [
  `CREATE TABLE IF NOT EXISTS price_alerts (
    id TEXT PRIMARY KEY, symbol TEXT NOT NULL, target_price DOUBLE PRECISION NOT NULL,
    direction TEXT NOT NULL CHECK (direction IN ('above','below')), label TEXT, note TEXT,
    active BOOLEAN NOT NULL DEFAULT true, triggered_at TIMESTAMPTZ, triggered_price DOUBLE PRECISION,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  "CREATE INDEX IF NOT EXISTS price_alerts_symbol_idx ON price_alerts(symbol)",
];

export const ensureMarketInternalsSchema = () => run("market-internals", MARKET_INTERNALS_DDL);
export const ensurePriceAlertsSchema = () => run("price-alerts", PRICE_ALERTS_DDL);

export const NEWS_ACCURACY_DDL = [
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS price_at_alert DOUBLE PRECISION",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS price_15m DOUBLE PRECISION",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS price_60m DOUBLE PRECISION",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS move_15m_pct DOUBLE PRECISION",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS move_60m_pct DOUBLE PRECISION",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS outcome_15m TEXT",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS outcome_60m TEXT",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS evaluated_15m_at TIMESTAMPTZ",
  "ALTER TABLE news_catalysts ADD COLUMN IF NOT EXISTS evaluated_60m_at TIMESTAMPTZ",
];

export const TRADE_FEEDBACK_DDL = [
  `CREATE TABLE IF NOT EXISTS trade_feedback (
    id TEXT PRIMARY KEY, target_type TEXT NOT NULL CHECK (target_type IN ('trade','decision','brief')),
    target_id TEXT NOT NULL, symbol TEXT, reaction TEXT, note TEXT NOT NULL,
    unread BOOLEAN NOT NULL DEFAULT true, read_at TIMESTAMPTZ, created_at TIMESTAMPTZ NOT NULL DEFAULT NOW())`,
  "CREATE INDEX IF NOT EXISTS trade_feedback_unread_idx ON trade_feedback(unread, created_at DESC)",
  "CREATE INDEX IF NOT EXISTS trade_feedback_target_idx ON trade_feedback(target_type, target_id)",
];

export const ensureNewsAccuracySchema = () => run("news-accuracy", NEWS_ACCURACY_DDL);
export const ensureFeedbackSchema = () => run("feedback", TRADE_FEEDBACK_DDL);

export const TICKER_HISTORY_DDL = [
  `CREATE TABLE IF NOT EXISTS ticker_history (
    id BIGSERIAL PRIMARY KEY, symbol TEXT NOT NULL, asset_class TEXT NOT NULL DEFAULT 'stock',
    event_type TEXT NOT NULL DEFAULT 'viewed', display_label TEXT NOT NULL DEFAULT '', legs JSONB,
    price DOUBLE PRECISION, source TEXT NOT NULL DEFAULT 'web', created_at TIMESTAMPTZ NOT NULL DEFAULT NOW())`,
  "CREATE INDEX IF NOT EXISTS ticker_history_created_idx ON ticker_history(created_at DESC)",
  "CREATE INDEX IF NOT EXISTS ticker_history_event_idx ON ticker_history(event_type, created_at DESC)",
  "CREATE INDEX IF NOT EXISTS ticker_history_asset_idx ON ticker_history(asset_class, created_at DESC)",
];
export const ensureTickerHistorySchema = () => run("ticker-history", TICKER_HISTORY_DDL);

/** Round 8: AI fleet (additive only — new tables, never alters existing ones). */
export const AI_FLEET_DDL = [
  `CREATE TABLE IF NOT EXISTS ai_fleet_accounts (
    account_id TEXT PRIMARY KEY, display_name TEXT NOT NULL, provider TEXT NOT NULL,
    models JSONB NOT NULL DEFAULT '[]'::jsonb, billing_mode TEXT NOT NULL DEFAULT 'flat',
    monthly_cost_usd DOUBLE PRECISION NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'unknown',
    remaining_pct DOUBLE PRECISION, balance_usd DOUBLE PRECISION, credits_remaining DOUBLE PRECISION,
    primary_window TEXT, windows JSONB NOT NULL DEFAULT '[]'::jsonb, resets_at TIMESTAMPTZ,
    source TEXT NOT NULL DEFAULT 'collector', collector_machine TEXT, detail TEXT,
    is_primary BOOLEAN NOT NULL DEFAULT true, last_synced_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW())`,
  `CREATE TABLE IF NOT EXISTS ai_fleet_daily_usage (
    account_id TEXT NOT NULL, usage_date DATE NOT NULL, used_pct DOUBLE PRECISION NOT NULL DEFAULT 0,
    spend_usd DOUBLE PRECISION NOT NULL DEFAULT 0, credits_used DOUBLE PRECISION NOT NULL DEFAULT 0,
    samples INTEGER NOT NULL DEFAULT 1, updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (account_id, usage_date))`,
  `CREATE TABLE IF NOT EXISTS ai_fleet_sync_requests (
    id BIGSERIAL PRIMARY KEY, requested_by TEXT NOT NULL DEFAULT 'dashboard', status TEXT NOT NULL DEFAULT 'pending',
    requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), completed_at TIMESTAMPTZ, claimed_by TEXT)`,
  `CREATE TABLE IF NOT EXISTS ai_fleet_reauth_sessions (
    id TEXT PRIMARY KEY, account_id TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
    verification_url TEXT, user_code TEXT, instructions TEXT, collector_machine TEXT,
    requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), expires_at TIMESTAMPTZ, updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW())`,
  `CREATE TABLE IF NOT EXISTS ai_fleet_alert_state (
    alert_key TEXT PRIMARY KEY, last_status TEXT NOT NULL, last_alerted_at TIMESTAMPTZ NOT NULL DEFAULT NOW())`,
];
export const ensureAiFleetSchema = () => run("ai-fleet", AI_FLEET_DDL);

/** Round 9: cashflows (deposits/withdrawals) — additive only. */
export const CASHFLOWS_DDL = [
  `CREATE TABLE IF NOT EXISTS portfolio_cashflows (
    id BIGSERIAL PRIMARY KEY, occurred_at TIMESTAMPTZ NOT NULL DEFAULT now(), amount DOUBLE PRECISION NOT NULL,
    flow_type TEXT NOT NULL CHECK (flow_type IN ('deposit', 'withdrawal')), note TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  "CREATE INDEX IF NOT EXISTS idx_portfolio_cashflows_occurred ON portfolio_cashflows (occurred_at DESC)",
  "ALTER TABLE portfolio_snapshots ADD COLUMN IF NOT EXISTS cash_flow DOUBLE PRECISION",
];
export const ensureCashflowsSchema = () => run("cashflows", CASHFLOWS_DDL);

/** Round 9: weekly Sunday-night scorecards — additive only. */
export const WEEKLY_SCORECARD_DDL = [
  `CREATE TABLE IF NOT EXISTS weekly_scorecards (
    week_start DATE PRIMARY KEY, payload JSONB NOT NULL DEFAULT '{}'::jsonb, summary_note TEXT NOT NULL DEFAULT '',
    generated_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
];
export const ensureWeeklyScorecardSchema = () => run("weekly-scorecard", WEEKLY_SCORECARD_DDL);

/** Fleet Manager port: triage state, settings, review packets, lane-control audit — additive only. */
export const FLEET_MANAGER_DDL = [
  `CREATE TABLE IF NOT EXISTS fleet_alert_states (
    alert_key TEXT PRIMARY KEY, state TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active', 'acknowledged', 'snoozed')),
    snoozed_until TIMESTAMPTZ, updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS fleet_settings (
    id TEXT PRIMARY KEY, settings JSONB NOT NULL DEFAULT '{}'::jsonb, updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS fleet_review_items (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'approved', 'needs_fix')),
    image_a TEXT, image_b TEXT, annotations JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
  `CREATE TABLE IF NOT EXISTS fleet_lane_control_log (
    id BIGSERIAL PRIMARY KEY, lane_id TEXT NOT NULL, action TEXT NOT NULL CHECK (action IN ('pause', 'resume', 'restart')),
    reason TEXT, forwarded_to_relay BOOLEAN NOT NULL DEFAULT false, status TEXT NOT NULL, message TEXT NOT NULL DEFAULT '',
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT now())`,
];
export const ensureFleetManagerSchema = () => run("fleet-manager", FLEET_MANAGER_DDL);
