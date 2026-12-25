# Alena Mission Control (web)

Public-HTTPS dashboard + ingest API for the local watchers (Studio, ROGSTER, PROLED). Works where Tailscale is blocked. Next.js App Router + TypeScript + Neon Postgres. Read-only: it tracks positions but never places orders.

## Deploy (Vercel + Neon)

1. Create a Neon project; run `db/schema.sql` in the Neon SQL editor (idempotent).
2. Import the repo in Vercel with **Root Directory = `mission-control`**.
3. Set these environment variables (see `.env.example`):

| Var | Required | Purpose |
|---|---|---|
| `DATABASE_URL` | yes | Neon pooled connection string |
| `DASHBOARD_PASSWORD` | yes | Dashboard login |
| `SESSION_SECRET` | yes | Random 32+ bytes; signs the session cookie (`openssl rand -hex 32`) |
| `INGEST_API_KEY` | one of | Bearer key for watchers and cloud agents |
| `INGEST_HMAC_SECRET` | one of | Shared secret for `X-Signature: t=<unix>,v1=<hex>` ingest auth |
| `GROK_WEBHOOK_URL` | no | Defaults to the Grok Bot webhook (`https://api2.cursor.sh/automations/webhook/df5e6604-dca6-5de3-8c3c-a6e33fb59a8d`) |
| `GROK_WEBHOOK_TOKEN` | one of | Sent as `Authorization: Bearer` to the webhook |
| `GROK_WEBHOOK_SECRET` | one of | Signs outbound as `t=<unix>,v1=HMAC_SHA256(secret, "<t>.<body>")` |

If both Grok vars are set, both headers are sent.

## API

Machine auth (ingest, all `POST`): `Authorization: Bearer $INGEST_API_KEY` **or** `X-Signature: t=<unix>,v1=<hex>` where `hex = HMAC_SHA256(INGEST_HMAC_SECRET, "<t>.<raw body>")` (5 min tolerance). `GET` also accepts the dashboard session cookie.

| Route | POST | GET |
|---|---|---|
| `/api/heartbeat` | `{machine_id: studio\|rogster\|proled, gaming_mode, is_leader, lease_holder, lease_expires_at, cpu_pct, gpu_pct, ram_pct, temp_c}` | machines + computed failover |
| `/api/market` | snapshot or `{snapshots:[...]}` (symbol, price, vwap, orb_high, orb_low, ema9, ema20, rvol, atr, regime) | latest per symbol |
| `/api/positions` | symbol, side, qty, avg_entry, target_price, stop_price, trailing_stop, status | `?status=open` |
| `/api/shadow` | `{strategy:{id,name,...}}` and/or `{trade:{strategy_id,symbol,side,entry_price,exit_price}}` | leaderboard |
| `/api/catalysts` | scored headline; builds an Event Packet; \|score\| ≥ 0.7 is forwarded to Grok Bot | `?symbol=` |
| `/api/packets` | custom packet | `?symbol=&id=&limit=&format=md` (JSON default) |
| `/api/alerts/test` | sends `{"event_type":"test"}` to the Grok webhook | – |

```bash
curl -X POST https://<app>.vercel.app/api/alerts/test -H "Authorization: Bearer $INGEST_API_KEY"
```

Failover: first machine in Studio → ROGSTER → PROLED with a heartbeat < 90 s old and `gaming_mode=false` leads.

## Develop

```bash
cd mission-control && npm install && cp .env.example .env.local
npm test && npm run build && npm run dev
```
