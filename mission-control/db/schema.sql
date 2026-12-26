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
