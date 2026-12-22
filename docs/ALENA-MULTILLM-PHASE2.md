# Alena: MultiLLM — Phase 2 Architecture & Wire Contract

**Branch:** `feat/alena-multillm-p2` (branched off `feat/alena-multillm-p1` `90a689a`)
**Scope:**
1. **Hub Bearer Token Auth** (REST + WebSocket + Keychain storage in iOS/iPadOS)
2. **RDMA 100GB Heavy Reasoning Worker & Live Telemetry** (TB5 `10.77.77.x`, Studio 36 GB + M5 Pro 64 GB = 100 GB unified, exclusive dual-node lease locking, Soft Pause / Hard Swap, Local-Only enforcement)
3. **ROGSTER RTX 4070 Super Multimodal Media Forge** (streaming Image / Video / Audio generation with progressive preview frames, `GAMING.flag` auto-pause & clean resume, 12 GB VRAM auto-unload)
4. **Native SwiftUI Phase 2 UI & Multi-Device XCUITests** (all 4 iPhone Duo postures + exact place/draft preservation + 13" M4 iPad Pro 3-column Stage + non-intrusive inline banners)

---

## 1. Hub Bearer Token Authentication

### 1.1 Wire Contract
- **REST & SSE (`/api/v1/*`):** `Authorization: Bearer <token>` header on every request when `ALENA_HUB_TOKEN` is configured on the Hub.
- **WebSocket (`/api/v1/ws`):** Accept token via ANY of:
  1. `Authorization: Bearer <token>` HTTP upgrade header (native `URLSessionWebSocketTask` on iOS/iPadOS)
  2. `Sec-WebSocket-Protocol: alena.v1, bearer.<token>` (echo `alena.v1` in response)
  3. Query parameter `?token=<token>` (fallback for clients that cannot set upgrade headers)
- **Local-only / Unauthenticated Mode:** If `ALENA_HUB_TOKEN` is unset and Hub binds `127.0.0.1`, requests without a token remain permitted. Non-localhost binds require `ALENA_HUB_TOKEN`.

### 1.2 iOS/iPadOS Keychain Storage (`AlenaCore`)
- `AlenaKeychainStore` (in `Packages/AlenaCore`):
  - Service: `com.asifalfheim.tensorfold.alena.hub`
  - Account: `hub_bearer_token`
  - Uses `Security.framework` on Apple platforms (`#if canImport(Security)`) with an in-memory fallback on Linux so `swift test` runs cleanly on the Linux box.
  - Supports `saveToken(_:)`, `loadToken() -> String?`, `deleteToken()`.
- `LiveAlenaHubClient` / `AlenaHubClient`:
  - Accepts optional `token: String?` (and `tokenProvider: (@Sendable () -> String?)?`).
  - Injects `Authorization: Bearer <token>` on all REST, SSE, and WebSocket requests when non-empty.

---

## 2. RDMA 100GB Heavy Reasoning Worker & Telemetry

### 2.1 Dual-Node Exclusive Lease Locking
- `node_rdma` represents the Thunderbolt 5 RDMA cluster (`10.77.77.x`, 100 GB combined: `node_studio` 36 GB + `node_m5pro` 64 GB).
- Acquiring a lease on `node_rdma` MUST atomically lock both `node_studio` and `node_m5pro` (and vice versa: if either `node_studio` or `node_m5pro` is leased by another session, `node_rdma` reports busy / requires Soft Pause or Hard Swap).
- Supports **Soft Pause** (finish current token/checkpoint, save cursor, release lease cleanly) and **Hard Swap** (abort active job immediately, unload if needed, transfer lease to requesting session).
- **Local-Only Lock:** When `session.localOnly == true`, RDMA Heavy Reasoning (`node_rdma`) is **allowed** (100% local TB5 cluster), while all cloud engines (`eng_*`) remain strictly blocked.

### 2.2 RDMA Telemetry Model (`RDMAClusterTelemetry`)
JSON keys (`camelCase`, ISO-8601 UTC timestamps):
```json
{
  "clusterNodeId": "node_rdma",
  "subnet": "10.77.77.x",
  "tb5LinkState": "connected | degraded | disconnected",
  "tb5BandwidthGbps": 80.0,
  "combinedTotalMemoryGB": 100.0,
  "combinedUsedMemoryGB": 62.4,
  "combinedFreeMemoryGB": 37.6,
  "studioMemoryUsedGB": 22.4,
  "studioMemoryTotalGB": 36.0,
  "m5ProMemoryUsedGB": 40.0,
  "m5ProMemoryTotalGB": 64.0,
  "loadedModelId": "deepseek-r1-70b-mlx-q4",
  "tokensPerSec": 28.4,
  "autoUnloadRemainingSeconds": 840,
  "exclusiveLeaseSessionId": "sess_01",
  "lockedPeerNodeIds": ["node_studio", "node_m5pro"],
  "updatedAt": "2026-12-21T21:10:00Z"
}
```

### 2.3 Hub Worker & Endpoints
- `hub/src/workers/rdma-worker.ts`:
  - OpenAI-compatible / MLX distributed streaming worker adapter targeting configurable `ALENA_RDMA_ENDPOINT` (default `http://10.77.77.1:8088/v1/chat/completions`), with deterministic mock/local fallback for unit tests.
  - Emits `thinking` and `token` chunks plus `nodeTelemetry` events carrying `RDMAClusterTelemetry`.
  - Tracks idle auto-unload countdown and unloads cleanly after idle expiry.
- REST Endpoints:
  - `GET /api/v1/rdma/telemetry` -> `RDMAClusterTelemetry`
  - `POST /api/v1/rdma/swap` -> `{ sessionId, mode: "softPause" | "hardSwap", modelId? }`

---

## 3. ROGSTER RTX 4070 Super Multimodal Media Forge

### 3.1 Media Forge Request & Progressive Envelope
- `MediaForgeKind`: `"image" | "video" | "audio"`
- `MediaForgeRequest`:
  - `sessionId`, `prompt`, `kind`: `MediaForgeKind`
  - `aspectRatio`: optional (`"1:1" | "16:9" | "9:16" | "4:3"`)
  - `durationSeconds`: optional (for video/audio, e.g. `4 | 8 | 15`)
  - `voicePreset`: optional (for audio, e.g. `"alena_warm" | "studio_neutral" | "narrator"`)
  - `modelId`: optional override
- `GamingFlagStatus`:
  - `active: boolean`
  - `source: "flagFile" | "manual" | "process"`
  - `pausedJobIds: string[]`
  - `bannerText: string | null`
  - `updatedAt: string`
- `MediaForgeProgress`:
  - `jobId`, `artifactId`, `kind`, `progress` (0.0...1.0), `step`, `totalSteps`, `etaSeconds`, `vramUsedGB`, `vramTotalGB` (12.0), `previewUrl`, `previewDataBase64`, `pausedForGaming: boolean`
- SSE Events (over existing `jobId:seq` stream):
  - `artifactProgress`: carries `MediaForgeProgress`
  - `artifactReady`: carries finalized `Block` (`kind: "image" | "video" | "audio"`, `mimeType`, `sourceNodeId: "node_rogster"`, `sourceNodeUrl`, `previewUrl`, `progress: 1.0`)
  - `jobPaused`: emitted immediately when `GAMING.flag` flips to `true` (non-intrusive banner, zero job loss)
  - `nodeTelemetry`: includes `vramUsedGB`, `vramTotalGB: 12`, `gamingFlag`

### 3.2 Hub Worker & Endpoints
- `hub/src/workers/rogster-media.ts`:
  - Streaming Media Forge worker supporting `image`, `video`, and `audio` generation with progressive preview frames.
  - Monitors `GAMING.flag` (configurable file path or injected state provider): auto-pauses active media jobs when `GAMING.flag` is present, emits `jobPaused` + non-intrusive status banner, and resumes cleanly from last step when cleared.
  - Enforces 12 GB VRAM budget with idle auto-unload.
- REST Endpoints:
  - `POST /api/v1/sessions/:id/forge` -> creates message + starts streaming Media Forge job (`MediaForgeRequest`)
  - `GET /api/v1/rogster/gaming-flag` -> `GamingFlagStatus`
  - `POST /api/v1/rogster/gaming-flag` -> `{ active: boolean }` (for testing / manual toggle)

---

## 4. Accessibility Identifiers (Phase 2 UI Contract)
- `alena.hub.token` — Keychain-backed Hub Bearer Token secure field
- `alena.rdma.card` — RDMA 100GB Cluster Telemetry Card
- `alena.forge.panel` — ROGSTER Media Forge panel / inline controls
- `alena.forge.mode.image` — Image mode pill
- `alena.forge.mode.video` — Video mode pill
- `alena.forge.mode.audio` — Audio mode pill
- `alena.forge.gamingPill` — Non-intrusive `GAMING.flag` paused pill
- `alena.artifact.image` — Native progressive Image artifact card
- `alena.artifact.video` — Native inline Video player artifact card
- `alena.artifact.audio` — Native inline Audio waveform player artifact card
