# Alena MultiLLM Hub

The M1 hub stores session branches, memories, style preferences, leases, approvals, usage, and resumable events in SQLite. It runs on Node 24 with built-in modules and native TypeScript. Runtime state lives in the database. The built-in node, engine, preset, and blueprint catalogs are seeded when the database opens.

## Run

```sh
cd hub
node src/server.ts --db alena-hub.sqlite --host 127.0.0.1 --port 8787
```

Use `--db :memory:` for an ephemeral instance. Run one hub process per database. `ALENA_HUB_DB`, `ALENA_HUB_HOST`, and `ALENA_HUB_PORT` supply defaults for the corresponding flags.

Set `ALENA_HUB_TOKEN` to require `Authorization: Bearer <token>` on REST, SSE, and WebSocket requests, including `/api/v1/health`. The CLI requires a token for network bindings. A loopback bind with an unset token allows unauthenticated local clients. Use a trusted network or terminate TLS at a reverse proxy for remote companions. Give trusted controllers the hub token and keep individual worker tokens on the hub.

```sh
# From the repository root
node --test hub/tests/*.test.ts

# From hub/
node --test
```

## Worker setup

Set `ALENA_WORKERS_JSON` to a JSON object keyed by node or engine ID. A value can be a base URL or an object with `url` and `token`. Each endpoint is a trusted adapter for the node or engine it represents.

```sh
export ALENA_WORKERS_JSON='{
  "node_studio": "http://studio.local:8090/",
  "node_rogster": "http://rogster.local:8090/",
  "eng_codex_plus": {"url": "http://127.0.0.1:8091/codex-plus/"}
}'
node src/server.ts --db alena-hub.sqlite
```

Adapters run the actual local runtime, CLI, or provider API and report usage for ledger accounting. Supply adapters for the participants in your deployment. The topology catalog is available before adapters are configured. Routing considers configured participants, health and gaming telemetry, model capabilities and memory fit, quota exhaustion, and existing leases. A local-only session or preset dispatches exclusively to trusted node adapters. Keep those adapters and their model processing on the local compute fabric.

The hub uses these adapter endpoints relative to each base URL:

- `POST model` applies `{ "action": "load" | "swap" | "unload", "modelId": string | null }` and returns a successful status after the node applies it. Node adapters implement this endpoint. The hub only publishes the new model state after a successful response.
- `POST turn` receives a `WorkerRequest` with the route, model, step, branch history, preceding pipeline outputs, injected memories, style instruction, and any saved decisions. Return UTF-8 newline-delimited JSON. A normal response ending completes the step. A failed response or broken connection lets the hub try a compatible participant.

Worker frames are numbered from `seq: 1` for each `(jobId, step.id, attempt)`. Supported `kind` values are `token` and `thinking` with `text`, `artifactProgress` and `artifactReady` with a `block`, `toolCall` with a `toolCall` object, and `usage` with partial or complete usage fields. Send cumulative usage for an attempt if reporting more than once. The hub records the latest measurement. Use a stable `artifactId` or block `id` across progress updates. Artifacts can carry source, preview, and HLS URLs or a cache path. Artifact bytes are served by the adapter or its artifact store.

The hub checkpoints each accepted frame before publishing it. An adapter receiving `resumeAfter` continues from the next sequence number for the same attempt. Adapters should retain generated frames or maintain a resumable generation checkpoint. Identical retransmissions are skipped, and a sequence gap fails the step. A different participant starts a fresh attempt. A soft pause or shutdown aborts the adapter request and releases the session's leases. Adapters should cancel work when the client disconnects and serialize requests that share a physical runtime. Startup recovers unfinished turns as paused.

Tool calls use a globally unique ID. The first `toolCall` frame adds the card and stops the request at that sequence. Once a human decides, the next request includes that decision in `approvals` and resumes after the card. The adapter enforces approval before performing any tool action and uses `(jobId, toolCall.id)` as an idempotency key if a request is retried.

### RDMA and ROGSTER

The CLI's built-in RDMA worker posts OpenAI-compatible streaming chat requests to `ALENA_RDMA_ENDPOINT`, which defaults to `http://10.77.77.1:8088/v1/chat/completions`. Set `ALENA_RDMA_MODEL_ENDPOINT` to the cluster's model controller for explicit load, swap, and unload. With the default configuration, chat requests select the model and idle unload posts the model control request to the sibling `/v1/model` URL. The controller must acknowledge successful unloading before the hub marks the model unloaded.

The RDMA worker reads optional `rdmaTelemetry` fields in upstream SSE chunks for measured bandwidth, link state, peer memory usage, and token rate. In their absence, the hub uses the configured topology, the catalog's loaded model budget, and the observed stream rate. A resumed OpenAI completion receives the saved partial response as conversation context. The hub preserves the existing output and appends the continuation.

Configure the ROGSTER adapter with `ALENA_ROGSTER_ENDPOINT` or `ALENA_WORKERS_JSON.node_rogster`. It receives `mediaForge`, `resumeAfter`, and `vramLimitGB: 12` in its `turn` request. For each `artifactProgress` frame, include a `block` and a `progress` object with `step`, `totalSteps`, `etaSeconds`, `vramUsedGB`, and either `previewUrl` or `previewDataBase64`. Finish with an `artifactReady` block carrying the same artifact ID, a media MIME type, and `sourceNodeUrl`.

The adapter must enforce the VRAM limit and save each reported render step so it can continue after the hub disconnects and unloads the model. Set `ALENA_ROGSTER_GAMING_FLAG` to the path visible to the hub. It defaults to `GAMING.flag` in the hub process's working directory. A present flag takes precedence over the manual toggle.

## Client API

REST bodies and event payloads use camelCase keys and UTC ISO-8601 timestamps. Errors return `{ "error": "..." }`. `GET /api/v1/state` provides the combined session, message, topology, lease, preset, blueprint, memory, style, and suggestion snapshot.

| Method | Path under `/api/v1` | Purpose |
| --- | --- | --- |
| GET | `/health`, `/state` | Health and full snapshot |
| GET, POST | `/sessions` | List or create sessions. Pass `blueprintId` to apply its defaults |
| GET, PATCH | `/sessions/:id` | Read or update session properties and select an `activeLeafMessageId` |
| POST | `/sessions/:id/pause` | Checkpoint with `{ "mode": "soft" }` or `{ "mode": "hard" }` |
| POST | `/sessions/:id/resume` | Reacquire available leases and resume a checkpoint. Pass `{ "mode": "hard" }` to take over leases from another session |
| GET, POST | `/sessions/:id/messages` | Read the DAG or submit `{ "prompt": "...", "parentId": "..." }`. Also accepts artifact `blocks`, `presetId`, and `memoryScope` |
| POST | `/sessions/:id/fork` | Rerun the existing conversation from `{ "fromMessageId": "...", "presetId": "..." }` |
| POST | `/sessions/:id/companion-role` | Set `{ "deviceId": "...", "role": "controller" \| "stage" \| "mirror" }` |
| GET | `/jobs/:id`, `/sessions/:id/ledger` | Job status and aggregate usage, including per-participant totals |
| GET | `/blueprints`, `/blueprints/:id`, `/presets`, `/presets/:id` | Built-in configurations |
| POST | `/nodes/:id/model` | Load, swap, or unload a model |
| PATCH | `/nodes/:id/policy` | Set `autoUnloadIdleMinutes`. A null value disables automatic unload |
| PATCH | `/nodes/:id/telemetry` | Report `online`, `gamingFlag`, `rdmaLinkActive`, or `freeMemoryGB` |
| GET | `/rdma/telemetry` | Cluster memory, link, lease, throughput, and idle-unload state |
| POST | `/rdma/swap` | Reserve the cluster for `sessionId` with `mode: "softPause" \| "hardSwap"` and optional `modelId` |
| POST | `/sessions/:id/forge` | Start an image, video, or audio job. Send `prompt`, `kind`, and optional `aspectRatio`, `durationSeconds`, `voicePreset`, or `modelId` |
| GET, POST | `/rogster/gaming-flag` | Read gaming and paused-job status or set the manual flag with `{ "active": true }` |
| PATCH | `/engines/:id` | Report `availability`, `weeklyQuotaPercentUsed`, or `resetAt` |
| POST | `/approvals/:toolCallId` | Submit `{ "decision": "approved" }` or `{ "decision": "rejected" }` |
| GET, POST | `/memories` | Filter by optional `scope` or create a fact |
| GET, PATCH, DELETE | `/memories/:id` | Read, edit, or remove a fact |
| GET, PATCH | `/style-profile` | Read or update communication preferences |
| GET | `/suggestions` | List quiet suggestions generated when turns finish |
| GET, POST | `/suggestions/:id/dismiss` | Read dismissal state or dismiss |
| GET | `/stream` | Replay and tail the event log |

Sending or forking returns HTTP `202` with a `jobId`. The active leaf is the default parent for a new prompt. Use `parentId: null` to start a new root. A fork creates a sibling or child according to the selected parent. A race puts each participant's answer under the same prompt, and the pipeline chains Draft, Critique, and Synthesize. Parallel Media Forge merges Studio text with available ROGSTER outputs. Jobs can also pass `hardSwap: true` when submitting a message or fork. Hard swap checkpoints the displaced session before transferring its leases.

The DeepSeek badge follows 09:00–21:00 Shanghai time, Monday through Friday. Each window falls on the preceding evening through the following morning in Eastern time, from 8 PM to 8 AM EST or 9 PM to 9 AM EDT.

### SSE and companions

Subscribe to `/api/v1/stream` with optional `sessionId` or `jobId` query filters. Each event has an `id` of `<jobId>:<seq>`. On reconnect, pass the last processed ID in `Last-Event-ID`. The hub replays later matching events in SQLite insertion order, then follows live updates. Use `jobCompleted.payload.messageIds` to find the finished outputs, and `jobError.payload.recoverable` to distinguish intermediate routing failures from terminal ones.

Connect iPhone Duo and iPad Pro to `/api/v1/ws` or `/ws/v1/live`. WebSocket clients can authenticate with the Bearer header, `Sec-WebSocket-Protocol: alena.v1, bearer.<token>` (the hub selects `alena.v1`), or `?token=<token>`. An optional `sessionId` scopes the snapshot and session events, and `jobId` scopes the event stream to a job. Reconnect with the last processed `jobId:seq` as `lastEventId` to replay later events. The hub sends `{ "type": "state", "state": ... }` followed by `{ "type": "event", "event": ... }`. A client can send one of the following JSON messages:

```json
{"type":"subscribe","sessionId":"sess_..."}
{"type":"companionRole","sessionId":"sess_...","deviceId":"ipad-pro-13","role":"stage"}
{"type":"sessionUpdate","sessionId":"sess_...","patch":{"activeLeafMessageId":"msg_..."}}
```

The two mutation commands emit a shared event and acknowledge the sender with the updated session. A subscribe command also accepts `jobId` and `lastEventId`.
