import { createHash, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import type { IncomingMessage, ServerResponse } from 'node:http';
import type { Socket } from 'node:net';
import { parseArgs } from 'node:util';
import { HubRepository, makeId, utcTimestamp } from './db.ts';
import { EventBus } from './events.ts';
import { LeaseManager } from './leases.ts';
import { Orchestrator } from './orchestrator.ts';
import { Sessions } from './sessions.ts';
import { HubError, mediaForgeKinds, roles, scopes } from './types.ts';
import type { Block, ComputeNode, Engine, GamingFlagStatus, HubEvent, MediaForgeRequest, MemoryFact, StyleProfile } from './types.ts';
import { block, boolean, identifier, integer, list, nullableId, number, object, oneOf, string } from './validate.ts';
import type { JsonObject } from './validate.ts';
import { HttpWorker } from './workers.ts';
import type { Worker } from './workers.ts';
import { RDMAReasoningWorker } from './workers/rdma-worker.ts';
import type { RDMAWorkerOptions } from './workers/rdma-worker.ts';
import { RogsterMediaForgeWorker } from './workers/rogster-media.ts';
import type { RogsterMediaOptions } from './workers/rogster-media.ts';
import { upgradeWebSocket, WebSocketPeer } from './websocket.ts';

interface HubOptions {
  databasePath?: string;
  clock?: () => Date;
  workers?: ReadonlyMap<string, Worker>;
  token?: string;
  maintenanceIntervalMs?: number;
  rdma?: Pick<RDMAWorkerOptions, 'endpoint' | 'modelEndpoint' | 'fetch' | 'controlModel'>;
  rogster?: Pick<RogsterMediaOptions, 'backend' | 'flagPath' | 'gamingState'> & { pollIntervalMs?: number };
  onError?: (error: unknown) => void;
}
const maxBodyBytes = 1_048_576;
const hash = (value: string) => createHash('sha256').update(value).digest();

function send(response: ServerResponse, status: number, data?: unknown): void {
  response.setHeader('Cache-Control', 'no-store');
  if (data === undefined) { response.writeHead(status).end(); return; }
  const body = JSON.stringify(data);
  response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(body) }).end(body);
}

async function readBody(request: IncomingMessage): Promise<JsonObject> {
  const length = Number(request.headers['content-length']);
  if (length > maxBodyBytes) throw new HubError(413, 'Request body is too large');
  if (request.headers['content-type'] && !/^application\/json(?:\s*;|$)/i.test(request.headers['content-type'])) {
    throw new HubError(415, 'Expected application/json');
  }
  const chunks: Buffer[] = [];
  let count = 0;
  for await (const chunk of request.iterator({ destroyOnReturn: false })) {
    count += chunk.length;
    if (count > maxBodyBytes) throw new HubError(413, 'Request body is too large');
    chunks.push(chunk);
  }
  if (!count) return {};
  try { return object(JSON.parse(Buffer.concat(chunks).toString('utf8'))); }
  catch (error) { throw error instanceof HubError ? error : new HubError(400, 'Invalid JSON'); }
}

function requestUrl(request: IncomingMessage): URL {
  if (!request.url?.startsWith('/') || request.url.startsWith('//')) throw new HubError(400, 'Invalid request URL');
  return new URL(request.url, 'http://hub.invalid');
}

function pathParts(url: URL): string[] {
  try { return url.pathname.slice(1).split('/').map(decodeURIComponent); }
  catch { throw new HubError(400, 'Invalid URL encoding'); }
}

function validateOrigin(request: IncomingMessage): void {
  const origin = request.headers.origin;
  if (!origin) return;
  try {
    const url = new URL(origin);
    if (['http:', 'https:'].includes(url.protocol) && url.host === request.headers.host) return;
  } catch { /* Reject invalid origins alongside cross-origin requests. */ }
  throw new HubError(403, 'Origin is not allowed');
}

function memoryInput(repository: HubRepository, input: JsonObject, current?: MemoryFact): MemoryFact {
  const now = repository.now();
  return {
    id: current?.id ?? makeId('mem'),
    scope: input.scope === undefined ? current?.scope ?? 'global' : oneOf(input.scope, 'scope', scopes),
    content: input.content === undefined && current ? current.content : string(input.content, 'content', 16_384),
    confidence: input.confidence === undefined ? current?.confidence ?? 1 : number(input.confidence, 'confidence', 0, 1),
    pinned: input.pinned === undefined ? current?.pinned ?? false : boolean(input.pinned, 'pinned'),
    sourceMessageId: input.sourceMessageId === undefined ? current?.sourceMessageId ?? null : nullableId(input.sourceMessageId, 'sourceMessageId'),
    createdAt: current?.createdAt ?? now, updatedAt: now,
  };
}

function userBlocks(input: JsonObject): Block[] {
  const prompt = input.prompt ?? input.text;
  const blocks = input.blocks === undefined ? [] : list(input.blocks, 'blocks', (item) => block(item), 64);
  if (prompt !== undefined) blocks.unshift({ id: makeId('blk'), kind: 'text', text: string(prompt, 'prompt', 262_144) });
  if (new Set(blocks.map((item) => item.id)).size !== blocks.length) throw new HubError(400, 'Duplicate block ID');
  return blocks;
}

function forgeInput(sessionId: string, input: JsonObject): MediaForgeRequest {
  if (input.sessionId !== undefined && identifier(input.sessionId, 'sessionId') !== sessionId) {
    throw new HubError(400, 'sessionId must match the path');
  }
  return {
    sessionId, prompt: string(input.prompt, 'prompt', 262_144), kind: oneOf(input.kind, 'kind', mediaForgeKinds),
    aspectRatio: input.aspectRatio === undefined ? undefined : oneOf(input.aspectRatio, 'aspectRatio', ['1:1', '16:9', '9:16', '4:3']),
    durationSeconds: input.durationSeconds === undefined ? undefined : number(input.durationSeconds, 'durationSeconds', 0.1, 3600),
    voicePreset: input.voicePreset === undefined ? undefined : identifier(input.voicePreset, 'voicePreset'),
    modelId: input.modelId === undefined ? undefined : identifier(input.modelId, 'modelId'),
  };
}

export function createHub(options: HubOptions = {}) {
  const repository = new HubRepository(options.databasePath, options.clock);
  const events = new EventBus(repository);
  const workers = new Map(options.workers);
  const rdma = new RDMAReasoningWorker({ ...options.rdma, clock: repository.clock, onTelemetry(request) {
    events.emit(request.jobId, request.sessionId, request.messageId, 'nodeTelemetry', rdmaTelemetry());
  } });
  function rdmaTelemetry() {
    return rdma.telemetry(repository.node('node_rdma'), repository.node('node_studio'),
      repository.node('node_m5pro'), repository.nodeActivity('node_rdma'));
  }
  if (!workers.has('node_rdma')) workers.set('node_rdma', rdma);
  const mediaBackend = options.rogster?.backend ?? workers.get('node_rogster') ??
    (process.env.ALENA_ROGSTER_ENDPOINT ? new HttpWorker(process.env.ALENA_ROGSTER_ENDPOINT) : undefined);
  const leases = new LeaseManager(repository, events, async (nodeId, action, modelId) => {
    const worker = workers.get(nodeId);
    if (!worker) throw new HubError(503, 'No worker is configured for this node');
    await worker.setModel?.(action, modelId);
  });
  function rogsterTelemetry(status: GamingFlagStatus, used?: number) {
    const node = repository.node('node_rogster');
    return { node, nodeId: node.id, vramUsedGB: used ?? node.totalMemoryGB - node.freeMemoryGB,
      vramTotalGB: 12, gamingFlag: status.active, gamingFlagStatus: status };
  }
  const rogster = new RogsterMediaForgeWorker({ ...options.rogster, backend: mediaBackend, clock: repository.clock,
    onStatus(status) {
      leases.setGamingFlag(status.active);
      events.emit('system_cluster', null, null, 'nodeTelemetry', rogsterTelemetry(status));
    },
    onPause(request, status, progress) {
      events.emit(request.jobId, request.sessionId, request.messageId, 'jobPaused', {
        ...status, mode: 'soft', reason: 'gaming', pausedForGaming: true,
      });
      if (progress) events.emit(request.jobId, request.sessionId, request.messageId, 'artifactProgress', progress);
    },
    onProgress(request, progress) {
      events.emit(request.jobId, request.sessionId, request.messageId, 'nodeTelemetry',
        rogsterTelemetry(rogster.status(), progress.vramUsedGB));
    },
    async onSuspendModel(request) { await leases.changeModel('node_rogster', 'unload', null, request.sessionId); },
    async onResumeModel(request) { await leases.changeModel('node_rogster', 'load', request.route.modelId, request.sessionId); },
  });
  if (mediaBackend) workers.set('node_rogster', rogster);
  const orchestrator = new Orchestrator(repository, events, leases, workers);
  const sessions = new Sessions(repository, events, leases);
  const token = options.token ?? process.env.ALENA_HUB_TOKEN;
  const credentials = token ? hash(token) : null;
  const streams = new Set<ServerResponse>();
  const peers = new Set<WebSocketPeer>();
  const sockets = new Set<Socket>();
  const operations = new Set<Promise<void>>();
  let closing: Promise<void> | undefined;

  let lastRDMA = '';
  function publishRDMA(): void {
    const { updatedAt, ...state } = rdmaTelemetry();
    const key = JSON.stringify(state);
    if (key === lastRDMA) return;
    lastRDMA = key;
    events.emit('system_cluster', null, null, 'nodeTelemetry', { ...state, updatedAt });
  }
  events.subscribe((event) => {
    if (event.kind === 'leaseUpdated') publishRDMA();
    if (event.kind === 'nodeTelemetry') {
      const node = (event.payload as { node?: ComputeNode }).node;
      if (node && ['node_rdma', 'node_studio', 'node_m5pro'].includes(node.id)) publishRDMA();
      if (node?.id === 'node_rogster' && !Object.hasOwn(event.payload as object, 'vramUsedGB')) {
        events.emit('system_cluster', null, null, 'nodeTelemetry', rogsterTelemetry(rogster.status()));
      }
    }
  });
  leases.setGamingFlag(rogster.refreshGamingFlag().active);

  function authorize(request: IncomingMessage, alternatives: string[] = []): void {
    validateOrigin(request);
    const header = /^Bearer\s+(\S+)$/i.exec(request.headers.authorization ?? '')?.[1];
    if (credentials && ![...(header ? [header] : []), ...alternatives].some((value) => timingSafeEqual(credentials, hash(value)))) {
      throw new HubError(401, 'A valid bearer token is required');
    }
  }

  function eventPosition(cursor: string | null | undefined): number {
    if (!cursor) return 0;
    const match = /^([A-Za-z0-9_.-]+):([1-9][0-9]*)$/.exec(cursor);
    if (!match || !Number.isSafeInteger(Number(match[2]))) throw new HubError(400, 'Invalid Last-Event-ID');
    return repository.eventPosition(match[1], Number(match[2]));
  }

  function snapshot(sessionId?: string) {
    return {
      nodes: repository.nodes(), engines: repository.engines(),
      sessions: sessionId ? [repository.session(sessionId)] : repository.sessions(),
      messages: repository.messages(sessionId), leases: leases.snapshot(), blueprints: repository.blueprints(),
      presets: repository.presets(), memories: repository.memories(), styleProfile: repository.styleProfile(),
      suggestions: repository.suggestions(sessionId),
    };
  }

  function stream(request: IncomingMessage, response: ServerResponse, url: URL): void {
    const cursor = request.headers['last-event-id'] ?? url.searchParams.get('lastEventId');
    const sessionId = url.searchParams.get('sessionId') ?? undefined;
    const jobId = url.searchParams.get('jobId') ?? undefined;
    if (sessionId !== undefined) repository.session(sessionId);
    if (jobId !== undefined) identifier(jobId, 'jobId');
    let position = eventPosition(cursor);
    response.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8', 'Cache-Control': 'no-cache, no-transform',
      Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
    });
    response.flushHeaders();
    streams.add(response);
    let blocked = false;
    const pump = () => {
      if (blocked || response.destroyed || response.writableEnded) return;
      for (const entry of repository.eventsAfter(position, sessionId, jobId)) {
        const { event } = entry;
        position = entry.position;
        if (!response.write(`id: ${event.jobId}:${event.seq}\nevent: ${event.kind}\ndata: ${JSON.stringify(event)}\n\n`)) {
          blocked = true;
          break;
        }
      }
    };
    const unsubscribe = events.subscribe(pump);
    const heartbeat = setInterval(() => {
      if (!blocked && !response.writableEnded) blocked = !response.write(': heartbeat\n\n');
    }, 15_000);
    heartbeat.unref();
    response.on('drain', () => { blocked = false; pump(); });
    response.once('close', () => {
      clearInterval(heartbeat);
      unsubscribe();
      streams.delete(response);
    });
    pump();
  }

  async function route(request: IncomingMessage, response: ServerResponse): Promise<void> {
    const url = requestUrl(request);
    const [api, version, resource, id, action, ...remainder] = pathParts(url);
    if (api !== 'api' || version !== 'v1' || remainder.length) throw new HubError(404, 'Endpoint was not found');
    const method = request.method;
    authorize(request);
    if (resource === 'health' && method === 'GET' && id === undefined) { send(response, 200, { ok: true, version: 1 }); return; }
    if (resource === 'rdma' && action === undefined) {
      if (id === 'telemetry' && method === 'GET') { send(response, 200, rdmaTelemetry()); return; }
      if (id === 'swap' && method === 'POST') {
        const input = await readBody(request);
        send(response, 200, await orchestrator.swapRDMA(identifier(input.sessionId, 'sessionId'),
          oneOf(input.mode, 'mode', ['softPause', 'hardSwap']),
          input.modelId === undefined ? undefined : identifier(input.modelId, 'modelId')));
        return;
      }
    }
    if (resource === 'rogster' && id === 'gaming-flag' && action === undefined) {
      if (method === 'GET') { send(response, 200, rogster.refreshGamingFlag()); return; }
      if (method === 'POST') { send(response, 200, rogster.setGamingFlag(boolean((await readBody(request)).active, 'active'))); return; }
    }
    if (resource === 'stream' && method === 'GET' && id === undefined) { stream(request, response, url); return; }
    if (resource === 'state' && method === 'GET' && id === undefined) { send(response, 200, snapshot()); return; }
    if (resource === 'presets' && method === 'GET' && action === undefined) {
      send(response, 200, id === undefined ? repository.presets() : repository.preset(id)); return;
    }
    if (resource === 'blueprints' && method === 'GET' && action === undefined) {
      send(response, 200, id === undefined ? repository.blueprints() : repository.blueprint(id)); return;
    }
    if (resource === 'sessions') {
      if (id === undefined && method === 'POST') { send(response, 201, sessions.create(await readBody(request))); return; }
      if (id === undefined && method === 'GET') { send(response, 200, repository.sessions()); return; }
      if (id && action === undefined && method === 'GET') { send(response, 200, repository.session(id)); return; }
      if (id && action === undefined && method === 'PATCH') { send(response, 200, sessions.patch(id, await readBody(request))); return; }
      if (id && method === 'GET' && action === 'messages') {
        repository.session(id);
        send(response, 200, repository.messages(id)); return;
      }
      if (id && method === 'GET' && action === 'ledger') { send(response, 200, repository.ledger(id)); return; }
      if (id && method === 'POST' && action) {
        const input = await readBody(request);
        if (action === 'forge') {
          const mediaForge = forgeInput(id, input);
          rogster.refreshGamingFlag();
          send(response, 202, orchestrator.start(id, { mediaForge, blocks: userBlocks({ prompt: mediaForge.prompt }) })); return;
        }
        if (action === 'pause') {
          send(response, 200, leases.pause(id, oneOf(input.mode, 'mode', ['soft', 'hard']))); return;
        }
        if (action === 'resume') {
          const mode = input.mode === undefined ? 'soft' : oneOf(input.mode, 'mode', ['soft', 'hard']);
          send(response, 200, orchestrator.resume(id, mode === 'hard')); return;
        }
        if (action === 'companion-role') {
          send(response, 200, sessions.companion(id, identifier(input.deviceId, 'deviceId'), oneOf(input.role, 'role', roles))); return;
        }
        if (action === 'messages' || action === 'fork') {
          const fork = action === 'fork';
          const parentId = fork ? identifier(input.fromMessageId, 'fromMessageId') : input.parentId === undefined ? undefined : nullableId(input.parentId, 'parentId');
          const presetId = fork || input.presetId !== undefined ? identifier(input.presetId, 'presetId') : undefined;
          const memoryScope = input.memoryScope === undefined ? undefined : oneOf(input.memoryScope, 'memoryScope', scopes);
          const hardSwap = input.hardSwap === undefined ? false : boolean(input.hardSwap, 'hardSwap');
          send(response, 202, orchestrator.start(id, { fork, parentId, presetId, memoryScope, hardSwap, blocks: fork ? undefined : userBlocks(input) })); return;
        }
      }
    }
    if (resource === 'jobs' && id && action === undefined && method === 'GET') {
      const job = repository.job(id);
      const gamingPaused = job.status === 'running' && rogster.status().pausedJobIds.includes(job.id);
      send(response, 200, { id: job.id, sessionId: job.sessionId, status: gamingPaused ? 'paused' : job.status, messageId: job.resultMessageId,
        createdAt: job.createdAt, endedAt: job.endedAt }); return;
    }
    if (resource === 'nodes' && id) {
      if (action === 'model' && method === 'POST') {
        const input = await readBody(request);
        const operation = oneOf(input.action, 'action', ['load', 'swap', 'unload']);
        const modelId = operation === 'unload' ? null : identifier(input.modelId, 'modelId');
        try { send(response, 200, await leases.changeModel(id, operation, modelId)); }
        catch (error) { if (error instanceof HubError) throw error; throw new HubError(502, 'Worker model operation failed'); }
        return;
      }
      if (action === 'policy' && method === 'PATCH') {
        const input = await readBody(request);
        const minutes = input.autoUnloadIdleMinutes === null ? null : number(input.autoUnloadIdleMinutes, 'autoUnloadIdleMinutes', 0, 525_600);
        send(response, 200, leases.setPolicy(id, minutes)); return;
      }
      if (action === 'telemetry' && method === 'PATCH') {
        const input = await readBody(request);
        const patch: Partial<ComputeNode> = {};
        for (const key of ['online', 'gamingFlag', 'rdmaLinkActive'] as const) {
          if (input[key] !== undefined) patch[key] = boolean(input[key], key);
        }
        if (input.freeMemoryGB !== undefined) patch.freeMemoryGB = number(input.freeMemoryGB, 'freeMemoryGB', 0, 1_000_000);
        if (id === 'node_rogster' && patch.gamingFlag !== undefined) {
          rogster.setGamingFlag(patch.gamingFlag);
          delete patch.gamingFlag;
        }
        if (Object.keys(patch).length) send(response, 200, leases.setNodeTelemetry(id, patch));
        else send(response, 200, repository.node(id));
        return;
      }
    }
    if (resource === 'engines' && id && action === undefined && method === 'PATCH') {
      const input = await readBody(request);
      const patch: Partial<Engine> = {};
      if (input.availability !== undefined) patch.availability = oneOf(input.availability, 'availability', ['free', 'offline', 'quotaLow']);
      if (input.weeklyQuotaPercentUsed !== undefined) patch.weeklyQuotaPercentUsed = number(input.weeklyQuotaPercentUsed, 'weeklyQuotaPercentUsed', 0, 100);
      if (input.resetAt !== undefined) {
        const value = input.resetAt === null ? null : string(input.resetAt, 'resetAt');
        if (value !== null && (!/^\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:\d{2})$/.test(value) || !Number.isFinite(Date.parse(value)))) {
          throw new HubError(400, 'resetAt must include an ISO-8601 time zone');
        }
        patch.resetAt = value === null ? null : utcTimestamp(new Date(value));
      }
      send(response, 200, leases.setEngineTelemetry(id, patch)); return;
    }
    if (resource === 'approvals' && id && action === undefined && method === 'POST') {
      const input = await readBody(request);
      send(response, 200, orchestrator.approve(id, oneOf(input.decision, 'decision', ['approved', 'rejected']))); return;
    }
    if (resource === 'memories' && action === undefined) {
      if (method === 'GET') {
        const scope = url.searchParams.get('scope');
        send(response, 200, id ? repository.memory(id) : repository.memories(scope === null ? undefined : oneOf(scope, 'scope', scopes))); return;
      }
      if (method === 'POST' && id === undefined) { send(response, 201, repository.saveMemory(memoryInput(repository, await readBody(request)))); return; }
      if (method === 'PATCH') {
        const input = await readBody(request);
        const current = repository.memory(id ?? identifier(input.id ?? url.searchParams.get('id'), 'id'));
        send(response, 200, repository.saveMemory(memoryInput(repository, input, current))); return;
      }
      if (method === 'DELETE') {
        const match = id ?? url.searchParams.get('id') ?? identifier((await readBody(request)).id, 'id');
        repository.deleteMemory(match);
        send(response, 204); return;
      }
    }
    if (resource === 'style-profile' && id === undefined) {
      if (method === 'GET') { send(response, 200, repository.styleProfile()); return; }
      if (method === 'PATCH') {
        const input = await readBody(request);
        const profile: StyleProfile = { ...repository.styleProfile(), updatedAt: repository.now() };
        if (input.brevity !== undefined) profile.brevity = oneOf(input.brevity, 'brevity', ['concise', 'balanced', 'detailed']);
        if (input.directness !== undefined) profile.directness = number(input.directness, 'directness', 0, 1);
        if (input.preferTables !== undefined) profile.preferTables = boolean(input.preferTables, 'preferTables');
        if (input.preferCodeFirst !== undefined) profile.preferCodeFirst = boolean(input.preferCodeFirst, 'preferCodeFirst');
        if (input.toneNotes !== undefined) profile.toneNotes = list(input.toneNotes, 'toneNotes', (item) => string(item, 'tone note', 4096));
        send(response, 200, repository.saveStyleProfile(profile)); return;
      }
    }
    if (resource === 'suggestions') {
      if (method === 'GET' && id === undefined) { send(response, 200, repository.suggestions()); return; }
      if (id && action === 'dismiss' && (method === 'GET' || method === 'POST')) {
        let suggestion = repository.suggestion(id);
        if (method === 'POST' && !suggestion.dismissed) {
          suggestion = repository.saveSuggestion({ ...suggestion, dismissed: true });
          events.emit(`system_${suggestion.sessionId}`, suggestion.sessionId, null, 'sessionUpdated', { suggestion });
        }
        send(response, 200, suggestion); return;
      }
    }
    throw new HubError(404, 'Endpoint was not found');
  }

  const server = createServer((request, response) => {
    const pending = route(request, response).catch((error: unknown) => {
      if (!(error instanceof HubError)) options.onError?.(error);
      if (response.headersSent || response.destroyed) { response.destroy(); return; }
      const status = error instanceof HubError ? error.status : 500;
      if (status === 401) response.setHeader('WWW-Authenticate', 'Bearer');
      if (status === 413) response.setHeader('Connection', 'close');
      send(response, status, { error: error instanceof HubError ? error.message : 'Internal server error' });
    });
    operations.add(pending);
    void pending.then(() => operations.delete(pending), () => operations.delete(pending));
  });
  server.on('connection', (socket) => {
    sockets.add(socket);
    socket.once('close', () => sockets.delete(socket));
  });
  server.on('upgrade', (request, socket, head) => {
    const reject = (status: number, reason: string) => socket.end(`HTTP/1.1 ${status} ${reason}\r\nConnection: close\r\n` +
      (status === 401 ? 'WWW-Authenticate: Bearer\r\n' : '') + 'Content-Length: 0\r\n\r\n');
    try {
      const url = requestUrl(request);
      if (!['/api/v1/ws', '/ws/v1/live'].includes(url.pathname)) { reject(404, 'Not Found'); return; }
      const protocols = request.headers['sec-websocket-protocol']?.split(',').map((protocol) => protocol.trim()) ?? [];
      const alena = protocols.includes('alena.v1');
      const queryTokens = url.searchParams.getAll('token');
      const protocolTokens = alena ? protocols.filter((protocol) => protocol.startsWith('bearer.')).map((protocol) => protocol.slice(7)) : [];
      authorize(request, [...(queryTokens.length === 1 ? queryTokens : []), ...protocolTokens]);
      let sessionId = url.searchParams.get('sessionId') ?? undefined;
      let jobId = url.searchParams.get('jobId') ?? undefined;
      if (sessionId) repository.session(sessionId);
      if (jobId !== undefined) identifier(jobId, 'jobId');
      const cursor = request.headers['last-event-id'] ?? url.searchParams.get('lastEventId');
      let position = cursor ? eventPosition(cursor) : repository.latestEventPosition();
      const initialState = snapshot(sessionId);
      if (!upgradeWebSocket(request, socket, alena ? 'alena.v1' : undefined)) return;
      const matches = (event: HubEvent) => !sessionId || event.sessionId === sessionId || event.sessionId === null;
      const pump = () => {
        for (const entry of repository.eventsAfter(position, undefined, jobId)) {
          position = entry.position;
          if (matches(entry.event)) peer.send({ type: 'event', event: entry.event });
        }
        position = repository.latestEventPosition();
      };
      const peer = new WebSocketPeer(socket, (text) => {
        try {
          let message: JsonObject;
          try { message = object(JSON.parse(text)); } catch { throw new HubError(400, 'Invalid WebSocket JSON'); }
          const type = oneOf(message.type, 'type', ['subscribe', 'companionRole', 'sessionUpdate', 'ping']);
          if (type === 'ping') { peer.send({ type: 'pong' }); return; }
          if (type === 'subscribe') {
            const target = message.sessionId == null ? undefined : identifier(message.sessionId, 'sessionId');
            const filter = message.jobId == null ? undefined : identifier(message.jobId, 'jobId');
            const after = message.lastEventId == null ? repository.latestEventPosition()
              : eventPosition(string(message.lastEventId, 'lastEventId', 200));
            const state = snapshot(target);
            sessionId = target;
            jobId = filter;
            position = after;
            peer.send({ type: 'state', state });
            pump();
            return;
          }
          const target = identifier(message.sessionId ?? sessionId, 'sessionId');
          const session = type === 'companionRole'
            ? sessions.companion(target, identifier(message.deviceId, 'deviceId'), oneOf(message.role, 'role', roles))
            : sessions.patch(target, object(message.patch, 'patch'));
          peer.send({ type: 'ack', session });
        } catch (error) {
          peer.send({ type: 'error', status: error instanceof HubError ? error.status : 500,
            error: error instanceof HubError ? error.message : 'Internal server error' });
        }
      }, () => { unsubscribe(); peers.delete(peer); });
      const unsubscribe = events.subscribe(pump);
      peers.add(peer);
      peer.send({ type: 'state', state: initialState });
      pump();
      if (head.length) peer.receive(head);
    } catch (error) {
      const status = error instanceof HubError ? error.status : 500;
      reject(status, status === 401 ? 'Unauthorized' : status === 403 ? 'Forbidden' : status === 404 ? 'Not Found' : 'Bad Request');
    }
  });

  let maintenance: Promise<ComputeNode[]> | undefined;
  const interval = setInterval(() => {
    if (maintenance) return;
    maintenance = leases.autoUnloadIdleModels();
    void maintenance.then(() => { maintenance = undefined; publishRDMA(); },
      (error) => { maintenance = undefined; options.onError?.(error); });
  }, options.maintenanceIntervalMs ?? 15_000);
  interval.unref();
  const gamingMonitor = setInterval(() => {
    try { rogster.refreshGamingFlag(); } catch (error) { options.onError?.(error); }
  }, options.rogster?.pollIntervalMs ?? 250);
  gamingMonitor.unref();

  function close(): Promise<void> {
    closing ??= (async () => {
      clearInterval(interval);
      clearInterval(gamingMonitor);
      for (const response of streams) response.end();
      for (const peer of peers) peer.close();
      const stopped = new Promise<void>((resolve) => server.close(() => resolve()));
      for (const socket of sockets) socket.end();
      const forceClose = setTimeout(() => { for (const socket of sockets) socket.destroy(); }, 1_000);
      forceClose.unref();
      await stopped;
      clearTimeout(forceClose);
      await Promise.allSettled(operations);
      await orchestrator.close();
      await maintenance;
      repository.close();
    })();
    return closing;
  }

  return { server, repository, events, sessions, leases, orchestrator, close };
}

function main(): void {
  const { values } = parseArgs({ options: {
    help: { type: 'boolean' }, host: { type: 'string' }, port: { type: 'string' }, db: { type: 'string' },
  } });
  if (values.help) {
    console.log('Usage: node src/server.ts [--host ADDRESS] [--port PORT] [--db PATH]');
    return;
  }
  const host = values.host ?? process.env.ALENA_HUB_HOST ?? '127.0.0.1';
  const port = integer(Number(values.port ?? process.env.ALENA_HUB_PORT ?? 8787), 'port', 0, 65_535);
  const token = process.env.ALENA_HUB_TOKEN;
  if (!['127.0.0.1', '::1', 'localhost'].includes(host) && !token) throw new Error('ALENA_HUB_TOKEN is required when binding a network interface');
  const workers = new Map<string, Worker>();
  const config = object(JSON.parse(process.env.ALENA_WORKERS_JSON ?? '{}'), 'ALENA_WORKERS_JSON');
  for (const [id, value] of Object.entries(config)) {
    const worker = typeof value === 'string' ? { url: value } : object(value, `Worker ${id}`);
    workers.set(id, new HttpWorker(string(worker.url, 'Worker URL', 4096),
      worker.token === undefined ? undefined : string(worker.token, 'Worker token', 4096)));
  }
  const hub = createHub({ databasePath: values.db ?? process.env.ALENA_HUB_DB ?? 'alena-hub.sqlite', token, workers,
    onError: (error) => console.error(error) });
  hub.server.listen(port, host, () => {
    const address = hub.server.address();
    if (address && typeof address !== 'string') console.log(`Alena Hub listening on ${address.address}:${address.port}`);
  });
  process.once('SIGINT', () => void hub.close());
  process.once('SIGTERM', () => void hub.close());
}

if (import.meta.main) main();
