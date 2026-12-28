-- Mission Control schema (Neon Postgres). Idempotent: safe to re-run.

-- Layer 0: 3-machine failover. Studio #1 -> ROGSTER #2 -> PROLED #3
CREATE TABLE IF NOT EXISTS machine_heartbeats (
  machine_id        TEXT PRIMARY KEY CHECK (machine_id IN ('studio','rogster','proled')),
  priority          SMALLINT NOT NULL CHECK (priority BETWEEN 1 AND 3),
  gaming_mode       BOOLEAN NOT NULL DEFAULT FALSE,   -- ROGSTER: true = yield, do not lead
  is_leader         BOOLEAN NOT NULL DEFAULT FALSE,   -- machine's own claim of the active lease
  lease_holder      TEXT,                              -- who this machine believes holds the lease
  lease_expires_at  TIMESTAMPTZ,
  cpu_pct           REAL, gpu_pct REAL, ram_pct REAL, temp_c REAL,
  meta              JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_seen         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS market_snapshots (
  symbol      TEXT PRIMARY KEY,
  price       NUMERIC(14,4) NOT NULL,
  vwap        NUMERIC(14,4),
  orb_high    NUMERIC(14,4),
  orb_low     NUMERIC(14,4),
  ema9        NUMERIC(14,4),
  ema20       NUMERIC(14,4),
  rvol        REAL,
  atr         NUMERIC(14,4),
  regime      TEXT,                                   -- trend_up | trend_down | chop | ...
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- Rich daily-bar indicators (watcher computes from real bars; null when history is insufficient).
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_change NUMERIC(14,4);
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_change_pct REAL;
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_high NUMERIC(14,4);
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS day_low NUMERIC(14,4);
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS volume BIGINT;
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS rsi_14 REAL;
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS macd JSONB;            -- { line, signal, histogram }
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS trend_strength REAL;   -- 0..100 (ADX)
ALTER TABLE market_snapshots ADD COLUMN IF NOT EXISTS key_levels JSONB;      -- { support: [], resistance: [] }

-- Persistent ticker watchlist; SPY/QQQ/VIX are core and non-removable.
CREATE TABLE IF NOT EXISTS watchlist_symbols (
  symbol   TEXT PRIMARY KEY,
  core     BOOLEAN NOT NULL DEFAULT FALSE,
  added_by TEXT NOT NULL DEFAULT 'user',
  notes    TEXT,
  added_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO watchlist_symbols (symbol, core, added_by) VALUES ('SPY', TRUE, 'system'), ('QQQ', TRUE, 'system'), ('VIX', TRUE, 'system')
  ON CONFLICT (symbol) DO UPDATE SET core = TRUE;

-- Read-only tracking of positions held elsewhere; Mission Control never places orders.
CREATE TABLE IF NOT EXISTS position_monitors (
  id             BIGSERIAL PRIMARY KEY,
  symbol         TEXT NOT NULL,
  side           TEXT NOT NULL CHECK (side IN ('long','short')),
  qty            NUMERIC(18,6) NOT NULL,
  avg_entry      NUMERIC(14,4) NOT NULL,
  target_price   NUMERIC(14,4),
  stop_price     NUMERIC(14,4),
  trailing_stop  NUMERIC(14,4),
  status         TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed','stopped','target_hit')),
  read_only      BOOLEAN NOT NULL DEFAULT TRUE CHECK (read_only),
  opened_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- Options & multi-leg option strategies
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS instrument_type TEXT NOT NULL DEFAULT 'equity';  -- equity | option | multi_leg_option
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS underlying TEXT;
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS strategy_name TEXT;
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS legs JSONB NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS net_debit_credit NUMERIC(14,4);
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS net_type TEXT;                                  -- debit | credit
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS live_pnl NUMERIC(14,4);
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS dte INTEGER;
CREATE UNIQUE INDEX IF NOT EXISTS position_monitors_open_uq ON position_monitors(symbol, side) WHERE status = 'open';

-- Layer 2: What-If paper strategy tracker
CREATE TABLE IF NOT EXISTS shadow_strategies (
  id           TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  description  TEXT,
  parked       BOOLEAN NOT NULL DEFAULT TRUE,
  params       JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS shadow_trades (
  id           BIGSERIAL PRIMARY KEY,
  strategy_id  TEXT NOT NULL REFERENCES shadow_strategies(id) ON DELETE CASCADE,
  symbol       TEXT NOT NULL,
  side         TEXT NOT NULL CHECK (side IN ('long','short')),
  qty          NUMERIC(18,6) NOT NULL DEFAULT 1,
  entry_price  NUMERIC(14,4) NOT NULL,
  exit_price   NUMERIC(14,4),
  pnl          NUMERIC(14,4),
  r_multiple   REAL,
  opened_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  closed_at    TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS shadow_trades_strategy_idx ON shadow_trades(strategy_id, opened_at DESC);

-- Layer 3: news + predictive moves
CREATE TABLE IF NOT EXISTS news_catalysts (
  id             BIGSERIAL PRIMARY KEY,
  symbol         TEXT,
  headline       TEXT NOT NULL,
  source         TEXT,
  url            TEXT,
  published_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  score          REAL CHECK (score BETWEEN -1 AND 1),       -- sentiment/impact from LLM
  predicted_move_pct REAL,
  confidence     REAL CHECK (confidence BETWEEN 0 AND 1),
  scored_by      TEXT,                                       -- deepseek | local-llm | ...
  rationale      TEXT,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (headline, source)
);
CREATE INDEX IF NOT EXISTS news_catalysts_recent_idx ON news_catalysts(published_at DESC);

CREATE TABLE IF NOT EXISTS event_packets (
  id           BIGSERIAL PRIMARY KEY,
  catalyst_id  BIGINT REFERENCES news_catalysts(id) ON DELETE SET NULL,
  symbol       TEXT,
  title        TEXT NOT NULL,
  packet_json  JSONB NOT NULL,       -- structured packet for cloud agents
  packet_md    TEXT NOT NULL,        -- same packet as Markdown
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS event_packets_recent_idx ON event_packets(created_at DESC);

-- Layer 4: Native Apple Push Notifications (APNs) device registry
CREATE TABLE IF NOT EXISTS apns_devices (
  device_token TEXT PRIMARY KEY,
  environment  TEXT NOT NULL DEFAULT 'production' CHECK (environment IN ('production','sandbox')),
  bundle_id    TEXT NOT NULL DEFAULT 'com.asifalfheim.tensorfold',
  label        TEXT,
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Layer 5: live machine telemetry (also auto-applied by lib/migrate.ts)
ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS uptime_seconds BIGINT;
ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS power_state TEXT;
ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS battery_pct REAL;
ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS ram_used_gb REAL;
ALTER TABLE machine_heartbeats ADD COLUMN IF NOT EXISTS ram_total_gb REAL;

-- Layer 6: Robinhood MCP portfolio & trade hub (read-only mirror; also auto-applied by lib/migrate.ts)
CREATE TABLE IF NOT EXISTS portfolio_snapshots (
  id                     BIGSERIAL PRIMARY KEY,
  account_mask           TEXT NOT NULL,
  total_equity           NUMERIC(14,2) NOT NULL,
  cash                   NUMERIC(14,2) NOT NULL,
  buying_power           NUMERIC(14,2) NOT NULL,
  day_realized_pnl       NUMERIC(14,2) NOT NULL DEFAULT 0,
  day_unrealized_pnl     NUMERIC(14,2) NOT NULL DEFAULT 0,
  open_positions_count   INT NOT NULL DEFAULT 0,
  daily_trades_count     INT NOT NULL DEFAULT 0,
  daily_trades_limit     INT NOT NULL DEFAULT 2,
  max_risk_per_trade_pct REAL NOT NULL DEFAULT 25,
  daily_loss_cap_pct     REAL NOT NULL DEFAULT 24,
  meta                   JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at             TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS portfolio_trades (
  id           TEXT PRIMARY KEY,
  symbol       TEXT NOT NULL,
  strategy     TEXT,
  day_type     TEXT,
  side         TEXT,
  qty          NUMERIC(18,6),
  entry_price  NUMERIC(14,4),
  exit_price   NUMERIC(14,4),
  pnl          NUMERIC(14,2),
  outcome      TEXT CHECK (outcome IN ('win','loss','breakeven','open')),
  notes        TEXT,
  opened_at    TIMESTAMPTZ,
  closed_at    TIMESTAMPTZ,
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS portfolio_strategies (
  name        TEXT PRIMARY KEY,
  rating      SMALLINT CHECK (rating BETWEEN 1 AND 5),
  weight_pct  REAL,
  active      BOOLEAN NOT NULL DEFAULT TRUE,
  notes       TEXT,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Round 1 (Alena: Trade Companion) — additive only.
ALTER TABLE portfolio_trades ADD COLUMN IF NOT EXISTS thought_process JSONB;
ALTER TABLE position_monitors ADD COLUMN IF NOT EXISTS thought_process JSONB;

CREATE TABLE IF NOT EXISTS market_bars (
  id BIGSERIAL PRIMARY KEY,
  symbol TEXT NOT NULL,
  timeframe TEXT NOT NULL DEFAULT '5m',        -- 1m | 5m | 15m | 1d
  ts TIMESTAMPTZ NOT NULL,
  open NUMERIC(14,4) NOT NULL, high NUMERIC(14,4) NOT NULL, low NUMERIC(14,4) NOT NULL, close NUMERIC(14,4) NOT NULL,
  volume NUMERIC(18,2) NOT NULL DEFAULT 0,
  vwap NUMERIC(14,4), ema9 NUMERIC(14,4), ema20 NUMERIC(14,4), rsi14 NUMERIC(8,2),
  UNIQUE (symbol, timeframe, ts)
);

CREATE TABLE IF NOT EXISTS portfolio_history (
  id BIGSERIAL PRIMARY KEY,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  account_mask TEXT NOT NULL,
  total_equity NUMERIC(14,2) NOT NULL,
  cash NUMERIC(14,2) NOT NULL DEFAULT 0,
  buying_power NUMERIC(14,2) NOT NULL DEFAULT 0,
  day_pnl NUMERIC(14,2) NOT NULL DEFAULT 0,
  total_pnl NUMERIC(14,2) NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS portfolio_history_recorded_idx ON portfolio_history(recorded_at);

CREATE TABLE IF NOT EXISTS trade_decisions (
  id TEXT PRIMARY KEY,
  timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  symbol TEXT NOT NULL,
  action TEXT NOT NULL CHECK (action IN ('enter','trim','exit','skip')),
  day_type TEXT, strategy TEXT, catalyst_summary TEXT,
  technical_triggers JSONB NOT NULL DEFAULT '[]'::jsonb,
  risk_math JSONB NOT NULL DEFAULT '{}'::jsonb,
  rationale TEXT NOT NULL,
  post_trade_lesson TEXT, position_id TEXT, trade_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS trade_decisions_ts_idx ON trade_decisions(timestamp DESC);

-- Round 3: Pre-Market Game Plan (9:00 AM ET) & Post-Close Replay (3:25 PM ET)
CREATE TABLE IF NOT EXISTS daily_briefs (
  id BIGSERIAL PRIMARY KEY,
  brief_date DATE NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('pre_market', 'post_close')),
  title TEXT NOT NULL,
  regime TEXT,
  summary TEXT NOT NULL DEFAULT '',
  bullets JSONB NOT NULL DEFAULT '[]'::jsonb,
  focus_symbols JSONB NOT NULL DEFAULT '[]'::jsonb,
  metrics JSONB NOT NULL DEFAULT '{}'::jsonb,
  lessons JSONB NOT NULL DEFAULT '[]'::jsonb,
  source TEXT NOT NULL DEFAULT 'brokerage_manager',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (brief_date, type)
);

-- Round 3: Daily Control Panel (pause entries, risk dial, reroll plan)
CREATE TABLE IF NOT EXISTS daily_control (
  trading_date DATE PRIMARY KEY,
  paused_new_entries BOOLEAN NOT NULL DEFAULT FALSE,
  risk_preference TEXT NOT NULL DEFAULT 'standard' CHECK (risk_preference IN ('conservative', 'standard', 'aggressive')),
  note TEXT,
  reroll_requested_at TIMESTAMPTZ,
  reroll_acknowledged_at TIMESTAMPTZ,
  updated_by TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Round 8: AI fleet (additive; also auto-applied by lib/migrate.ts)
CREATE TABLE IF NOT EXISTS ai_fleet_accounts (
  account_id TEXT PRIMARY KEY, display_name TEXT NOT NULL, provider TEXT NOT NULL,
  models JSONB NOT NULL DEFAULT '[]'::jsonb, billing_mode TEXT NOT NULL DEFAULT 'flat',
  monthly_cost_usd DOUBLE PRECISION NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'unknown',
  remaining_pct DOUBLE PRECISION, balance_usd DOUBLE PRECISION, credits_remaining DOUBLE PRECISION,
  primary_window TEXT, windows JSONB NOT NULL DEFAULT '[]'::jsonb, resets_at TIMESTAMPTZ,
  source TEXT NOT NULL DEFAULT 'collector', collector_machine TEXT, detail TEXT,
  is_primary BOOLEAN NOT NULL DEFAULT true, last_synced_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW());

CREATE TABLE IF NOT EXISTS ai_fleet_daily_usage (
  account_id TEXT NOT NULL, usage_date DATE NOT NULL, used_pct DOUBLE PRECISION NOT NULL DEFAULT 0,
  spend_usd DOUBLE PRECISION NOT NULL DEFAULT 0, credits_used DOUBLE PRECISION NOT NULL DEFAULT 0,
  samples INTEGER NOT NULL DEFAULT 1, updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (account_id, usage_date));

CREATE TABLE IF NOT EXISTS ai_fleet_sync_requests (
  id BIGSERIAL PRIMARY KEY, requested_by TEXT NOT NULL DEFAULT 'dashboard', status TEXT NOT NULL DEFAULT 'pending',
  requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), completed_at TIMESTAMPTZ, claimed_by TEXT);

CREATE TABLE IF NOT EXISTS ai_fleet_reauth_sessions (
  id TEXT PRIMARY KEY, account_id TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
  verification_url TEXT, user_code TEXT, instructions TEXT, collector_machine TEXT,
  requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), expires_at TIMESTAMPTZ, updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW());

CREATE TABLE IF NOT EXISTS ai_fleet_alert_state (
  alert_key TEXT PRIMARY KEY, last_status TEXT NOT NULL, last_alerted_at TIMESTAMPTZ NOT NULL DEFAULT NOW());

-- Round 9: deposits / withdrawals (additive only).
CREATE TABLE IF NOT EXISTS portfolio_cashflows (
  id          BIGSERIAL PRIMARY KEY,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  amount      DOUBLE PRECISION NOT NULL,
  flow_type   TEXT NOT NULL CHECK (flow_type IN ('deposit', 'withdrawal')),
  note        TEXT NOT NULL DEFAULT '',
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_portfolio_cashflows_occurred ON portfolio_cashflows (occurred_at DESC);
ALTER TABLE portfolio_snapshots ADD COLUMN IF NOT EXISTS cash_flow DOUBLE PRECISION;

-- Round 9: weekly Sunday-night scorecards (additive only).
CREATE TABLE IF NOT EXISTS weekly_scorecards (
  week_start   DATE PRIMARY KEY,
  payload      JSONB NOT NULL DEFAULT '{}'::jsonb,
  summary_note TEXT NOT NULL DEFAULT '',
  generated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
