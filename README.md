# Alena

A native SwiftUI **Mission Control** for iPhone, built for OLED (true `#000000`) and for iPhone Duo. No WebViews, no local
model, no Tailscale: it talks to Alena's Vercel/Neon API over plain public HTTPS, so it works on any Wi-Fi.

## Screens

| Tab | What it shows |
| --- | --- |
| Fleet | Failover chain `Studio -> ROGSTER [GAMING.flag] -> PROLED` with the live leader, heartbeats, CPU/RAM/temp, market-hours keepalive |
| Market | VWAP, ORB, 9/20 EMA, RVOL, ATR and regime per symbol, plus read-only position target/stop monitors |
| Shadow | What-if paper strategy leaderboard: virtual P&L, win rate, drawdown, trade log |
| News | Live headlines with predicted direction/impact, and Event Packets with one-tap **Copy Markdown** / **Copy JSON** |
| Settings | Server URL, API key (Keychain), refresh interval, Live/Demo mode, **Send Test Alert** |

With no server URL set the app runs in **Demo mode** with realistic data, so every screen and button works out of the box.

## Server API

`MissionControlClient` calls `GET /api/heartbeat`, `/api/market`, `/api/positions`, `/api/shadow`, `/api/catalysts`,
`/api/packets` and `POST /api/alerts/test`, sending `Authorization: Bearer <key>` and `X-API-Key: <key>`. Each list endpoint
may return a bare JSON array or an object wrapping it (`machines`, `indicators`, `positions`, `strategies`, `headlines`,
`packets`). Dates are ISO-8601 (with or without fractional seconds) or epoch seconds/milliseconds. The URL must be `https://`.

## iPhone Duo layouts

The posture comes from the live window size (`DuoPosture.resolve`), not the model name:

- `compact` (folded, under 500 pt wide): one column, bottom tab bar
- `portrait` (unfolded, tall): two columns, bottom tab bar
- `landscape` (unfolded, wide): three columns, side rail
- `tabletop` (half-folded, short window): content above, tab controls in the lower half

Selected tab, symbol and per-tab scroll position live in `LayoutCoordinator`, above the layout switch, so they survive
every fold and rotation.

## Build and test

```sh
swift test                      # MissionControl core + 34 unit tests, no simulator needed
xcodegen generate
xcodebuild -project Alena.xcodeproj -scheme Alena -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

`Sources/MissionControl` is the platform-neutral core (also a SwiftPM target); `Sources/UI` and `Sources/App` are SwiftUI and
build only through Xcode. The bundle id defaults to `org.example.alena`; set your own in Xcode or `project.yml`.

## Licence

AGPL-3.0-only, see [`LICENSE`](LICENSE). Names and logos are not licensed, see [`TRADEMARKS.md`](TRADEMARKS.md).
