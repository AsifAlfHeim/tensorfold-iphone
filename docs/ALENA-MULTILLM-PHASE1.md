# Alena: MultiLLM — Phase 1 Architecture & Wire Contract

**Branch:** `feat/alena-multillm-p1` (repo `AsifAlfHeim/tensorfold-iphone`, bundle ID `com.asifalfheim.tensorfold`, display name `Alena: MultiLLM`)
**Locked Scope:** All 21 Day-1 features + full native SwiftUI UI revamp across iPhone Duo (4 adaptive postures + exact place preservation), iPhone 16 Pro Max, and 13" M4 iPad Pro.

---

## 1. Shared Data & Wire Contract (Hub JSON <-> Swift `AlenaCore`)

All JSON uses `camelCase` keys and ISO-8601 UTC timestamps (`2026-12-21T21:00:00Z`).

### 1.1 Branching Chat DAG & Multimodal Artifact Envelope
```json
{
  "session": {
    "id": "sess_01",
    "title": "App Sprint: Alena MultiLLM",
    "status": "active | paused | idle | archived",
    "mode": "orchestrated | race",
    "localOnly": false,
    "presetId": "preset_rdma_council",
    "blueprintId": "bp_app_sprint",
    "activeLeafMessageId": "msg_04",
    "selectedNodeIds": ["node_studio", "node_m5pro", "node_rogster"],
    "selectedEngineIds": ["eng_codex_plus", "eng_deepseek_flash"],
    "companionRoles": {
      "iphone-duo": "controller",
      "ipad-pro-13": "stage"
    },
    "createdAt": "2026-12-21T21:00:00Z",
    "updatedAt": "2026-12-21T21:05:00Z"
  },
  "message": {
    "id": "msg_04",
    "sessionId": "sess_01",
    "parentId": "msg_03",
    "role": "user | assistant | system | tool",
    "branchLabel": "RDMA Heavy Reasoning",
    "blocks": [
      {
        "id": "blk_01",
        "artifactId": "art_01",
        "kind": "text | thinking | image | video | audio | codeDiff | file | toolCall",
        "text": "Markdown or diff text",
        "mimeType": "image/png",
        "sourceNodeId": "node_rogster",
        "sourceNodeUrl": "http://100.64.0.4:8080/artifacts/art_01.png",
        "localCachePath": "artifacts/art_01.png",
        "previewUrl": "http://100.64.0.4:8080/artifacts/art_01_thumb.jpg",
        "hlsUrl": null,
        "progress": 1.0,
        "toolCall": {
          "id": "tc_01",
          "toolName": "shell.run",
          "summary": "Run swift test on Mac Studio",
          "argumentsJson": "{\"cmd\":\"swift test\"}",
          "diffPreview": null,
          "approvalState": "pending | approved | rejected",
          "decidedAt": null
        }
      }
    ],
    "provenance": {
      "nodeId": "node_studio",
      "nodeName": "Mac Studio M5 Max",
      "modelId": "qwen3-32b-q4",
      "presetId": "preset_daily_brain",
      "engineId": null,
      "injectedMemoryIds": ["mem_01", "mem_02"],
      "tokensPerSec": 64.2,
      "latencyMs": 310
    },
    "createdAt": "2026-12-21T21:05:00Z"
  }
}
```

### 1.2 Resumable Event-Sourced Stream (`job_id` + `seq`)
Every SSE event carries `id: <jobId>:<seq>` and supports `Last-Event-ID` reconnect with zero lost tokens/frames:
```json
{
  "jobId": "job_01",
  "seq": 42,
  "sessionId": "sess_01",
  "messageId": "msg_04",
  "kind": "token | thinking | artifactProgress | artifactReady | toolApprovalRequested | toolApprovalResolved | nodeTelemetry | leaseUpdated | sessionUpdated | jobCompleted | jobPaused | jobError",
  "payload": {},
  "timestamp": "2026-12-21T21:05:01Z"
}
```

### 1.3 Memory Vault, Style Profile & Proactive Suggestions
- `AlenaMemoryFact`: `id`, `scope` (`global | appDev | personal | project`), `content`, `confidence` (0...1), `sourceMessageId`, `pinned`, `createdAt`, `updatedAt`.
- `CommunicationStyleProfile`: `brevity` (`concise | balanced | detailed`), `directness` (0...1), `preferTables` (bool), `preferCodeFirst` (bool), `toneNotes` ([String]), `updatedAt`.
- `ProactiveSuggestion`: `id`, `title`, `summary`, `sessionId`, `actionPresetId`, `dismissed`, `createdAt`.

### 1.4 Nodes, Per-Node Model Dropdown & Lease Table
Default cluster nodes:
1. `node_studio`: Mac Studio M5 Max (36 GB unified, 460 GB/s, TB5 RDMA peer)
2. `node_m5pro`: 16" MacBook Pro M5 Pro (64 GB unified, TB5 RDMA peer)
3. `node_rdma`: TB5 RDMA Cluster (100 GB combined Studio + M5 Pro, `10.77.77.x`)
4. `node_rogster`: ROGSTER PC (RTX 4070 Super 12 GB VRAM, `gamingFlag` boolean, image/video/audio media forge)
5. `node_m1`: 13" M1 MacBook Pro (8 GB, Always-On Memory & Session Hub)
6. `node_ipad`: 13" iPad Pro M4 (8 GB, Companion Stage / on-device small model)
7. `node_duo`: iPhone Duo (on-device Qwen4 fallback / Pocket Controller)

Each `AlenaComputeNode` has:
- `id`, `name`, `kind` (`macStudio | macBookPro | rdmaCluster | pcGpu | hub | ipad | iphoneDuo`)
- `online`, `totalMemoryGB`, `freeMemoryGB`, `rdmaLinkActive`, `gamingFlag`
- `loadedModelId` (nullable = Idle), `availableModels` (`[AlenaModelDescriptor]` with `id`, `name`, `memoryGB`, `cachedOnDisk`, `capabilities`: `chat | reasoning | vision | image | video | audio | code`)
- `autoUnloadIdleMinutes` (nullable = disabled), `activeLeaseSessionId` (nullable = Free)

### 1.5 Selectable Cloud & CLI Engines
Default engines:
- `eng_codex_plus`: ChatGPT Codex (Plus)
- `eng_codex_biz1`: ChatGPT Codex (biz1)
- `eng_codex_biz2`: ChatGPT Codex (biz2)
- `eng_claude_code`: Claude Code
- `eng_deepseek_flash`: DeepSeek (`deepseek-flash` default, China weekday peak-hour indicator 8 PM–8 AM ET Sun night–Fri morning)
- `eng_agy`: Gemini Antigravity (`agy`)
- `eng_grok_build`: Grok / Grok Bot / Grok Build

Each `AlenaCloudEngine` has: `id`, `name`, `provider`, `defaultModel`, `availability` (`free | busy | peakHours | quotaLow | offline`), `busySessionId`, `weeklyQuotaPercentUsed`, `resetAt`, `chinaPeakActive`, `localOnlyBlocked: true`.

### 1.6 Presets, Blueprints & Session Ledger
- `AlenaPreset`: `id`, `name`, `executionKind` (`single | pipeline | parallelMultimodal | race`), `steps` (`[PresetStep]`), `requiresLocalOnlySafe`.
  - Built-ins: *Daily Brain*, *RDMA Heavy Reasoning*, *Draft -> Critique -> Synthesize Council*, *Parallel Media Forge*, *Side-by-Side Race*.
- `AlenaSessionBlueprint`: *App Sprint*, *Media Lab*, *Private Think* (100% Local-Only), *RDMA Deep Council*.
- `AlenaSessionLedger`: `sessionId`, `inputTokens`, `outputTokens`, `avgTokensPerSec`, `mediaRenderSeconds`, `estimatedCostUsd`, `byParticipant` map.

---

## 2. Hub HTTP/SSE/WS Endpoints (`hub/`)
- `GET /api/v1/health`
- `GET /api/v1/state` — full snapshot (nodes, engines, sessions, leases, blueprints, memories, styleProfile, suggestions)
- `POST /api/v1/sessions` / `PATCH /api/v1/sessions/:id`
- `POST /api/v1/sessions/:id/pause` (`{ mode: "soft" | "hard" }`) / `POST /api/v1/sessions/:id/resume`
- `POST /api/v1/sessions/:id/messages` (send prompt, orchestrate or race, respects `localOnly` lock)
- `POST /api/v1/sessions/:id/fork` (`{ fromMessageId, presetId }`)
- `POST /api/v1/sessions/:id/companion-role` (`{ deviceId, role: "controller" | "stage" | "mirror" }`)
- `POST /api/v1/nodes/:id/model` (`{ action: "load" | "swap" | "unload", modelId? }`)
- `PATCH /api/v1/nodes/:id/policy` (`{ autoUnloadIdleMinutes }`)
- `POST /api/v1/approvals/:toolCallId` (`{ decision: "approved" | "rejected" }`)
- `GET/POST/PATCH/DELETE /api/v1/memories` + `GET/PATCH /api/v1/style-profile` + `GET/POST /api/v1/suggestions/:id/dismiss`
- `GET /api/v1/stream` (SSE with `Last-Event-ID` resumable `jobId:seq`)
- `WS /ws/v1/live` (live Duo <-> iPad bidirectional session sync)

---

## 3. Parallel Lane Ownership (Zero Merge Conflicts)
- **Lane 1 (`hub/`):** Complete M1 Hub server + SQLite + tests (Node 24 built-in `node:sqlite` + `node:test`).
- **Lane 2 (`Packages/AlenaCore/`):** Complete Swift 6 shared package + unit tests (`swift test`).
- **Lane 3 (`Sources/AlenaUI/`, `Sources/App/`, `Sources/UI/ContentView.swift`):** Complete revamped native SwiftUI UI for iPhone Duo (4 postures + place preservation), iPhone 16 Pro Max, and 13" iPad Pro Stage/Companion.
- **Lane 4 (`AlenaWidgets/`, `UITests/AlenaMultiLLMUITests.swift`, `project.yml`):** Live Activity / Dynamic Island widget extension + XcodeGen integration + comprehensive XCUITests + screenshot capture.
