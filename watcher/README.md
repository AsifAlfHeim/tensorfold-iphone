# Alena watcher

Python 3.11+ outbound-only observer. It has no trading client, MCP dependency,
order endpoint or broker write credentials. Tick processing has no intentional
delay; network latency and bounded queue backpressure mean zero wall-clock delay
cannot be guaranteed.

Install and run from this directory:

```sh
python3 -m venv .venv
.venv/bin/pip install -e '.[test]'
.venv/bin/pytest -q
.venv/bin/python daemon.py
```

Required environment: `MACHINE_ID=studio|rogster|proled`, `ALENA_URL` (HTTPS),
`ALENA_TOKEN`, `SYMBOLS=SPY,AAPL`, `MARKET_PROVIDER=replay|finnhub|alpaca|tradier`.
Replay requires `REPLAY_FILE` JSONL rows with symbol, price, volume and timezone-aware
timestamp. Live adapters use FINNHUB_API_KEY, ALPACA_API_KEY/ALPACA_SECRET_KEY
(optional ALPACA_FEED, default iex), or TRADIER_TOKEN respectively.

## Heartbeat integration contract

This lane does not implement Alena's server. Production requires an atomic shared
lease authority at POST /api/heartbeat, authenticated with ALENA_TOKEN. Requests
contain machine_id, priority and paused; responses contain leader, epoch and
lease_seconds (client caps at six seconds). The reference Election class shows
priority and expiry semantics. The server must enforce identity-bound priorities,
12-second presence expiration, atomic monotonically increasing epochs and reject
all stale epochs on /api/market, /api/positions, /api/shadow and /api/packets.
Never deploy separate election authorities per machine. Network failure closes
local leadership immediately. Lower-priority leaders can have a brief outstanding
request during preemption; server fencing is mandatory. External webhooks have
no fencing support, so receivers should deduplicate events.

ROGSTER checks D:\AI\gen3d\GAMING.flag every 100 ms and before publishing; flag
presence pauses it on every platform. Heartbeats continue every 2 s while paused
(plus one immediately when the flag flips). The watcher never keeps a machine awake:
no `caffeinate`, no Windows execution-state calls; sleep is managed by the OS. Use a
process supervisor to restart the daemon after failures.

## Positions and alerts

POSITIONS_FILE defaults to positions.json: JSON array containing id, symbol,
entry, quantity, target, stop and optional side (long/short). This is read-only
observation input, supplied by another lane; no Robinhood polling occurs.
GROK_SIGNING_SECRET enables Stripe-Signature HMAC of timestamp + '.' + exact body;
otherwise GROK_TOKEN enables Bearer auth. `Daemon.alert({'event_type':'test'})`
sends the supported test event while leased. Configure at least two push channels
using NTFY_URL, PUSHOVER_TOKEN/PUSHOVER_USER, and/or APNS_WEBHOOK. No live test
webhooks are sent by the unit suite. Alert deduplication is per process; restart
and failover can repeat alerts. Delivery failures are logged, not persisted.

## Calculations and news

VWAP and EMA9/20 operate on received trades, not candles. VWAP resets daily;
ORB is 09:30–09:45 ET. ATR uses completed minute bars with 14-period Wilder
smoothing. RVOL is cumulative volume divided by a configurable expected minute
volume (default 1000), not historical same-time RVOL. Missing bars are not fabricated.
Shadow strategies use one virtual share, no fees/slippage, and track realized plus
unrealized equity drawdown. State is in memory and warms again after restart.

NEWS_URL supplies JSON rows with id, headline, url, published_at. Polls occur every
NEWS_POLL_SECONDS (60). DEEPSEEK_API_KEY uses configurable DEEPSEEK_BASE_URL and
model deepseek-flash; fallback LOCAL_LLM_URL (default Ollama localhost:11434/v1)
can point at an MLX OpenAI-compatible server, with LOCAL_MODEL. Provider/model
availability must be verified in deployment. NEWS_SCORE_INTERVAL (10 seconds)
limits sequential calls; failures including rate limits fall back locally. Set DEEPSEEK_OFFPEAK_UTC_HOURS to comma-separated UTC hours allowed for cloud
scoring; outside those hours only local scoring runs. HTTP 429 establishes a cloud
cooldown using numeric Retry-After (60 seconds otherwise). Predictions are speculative and carry confidence and source metadata;
no guarantee is made that a headline precedes a move. Packets include JSON and
Markdown. Production credentials and provider integration were not exercised.

## AI fleet collectors

`ai_fleet.py` runs inside the daemon and reads usage metadata only (no inference). Accounts are split by owner:
`box_ai_fleet.py` on the Linux box owns `claude`, `codex_biz2` and `xultra`; Studio owns the rest, with other
machines as standby. `/api/ai-fleet` enforces the split. Local files, CLIs and the DeepSeek balance are read every
90 s; the Claude and Codex usage endpoints every 10 min (45 min from 11 PM to 7 AM ET). Rows carry the time of the
underlying observation in `last_synced_at`. Box commands: `python3 box_ai_fleet.py start|status|stop`, or
`--dry-run` / `--once`.
