import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { request } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { createHub } from '../src/server.ts';
import type { HubEvent, MediaForgeKind, MediaForgeProgress } from '../src/types.ts';
import type { Worker, WorkerRequest } from '../src/workers.ts';

const studio = 'node_studio';
const m5 = 'node_m5pro';
const rdma = 'node_rdma';
const rogster = 'node_rogster';
const cloud = 'eng_codex_plus';
const rdmaTelemetry = '/api/v1/rdma/telemetry';
const swap = '/api/v1/rdma/swap';
const gamingFlag = '/api/v1/rogster/gaming-flag';
const sessionPath = (id: string, action: string) => `/api/v1/sessions/${id}/${action}`;
const token = 'phase-2.test-token';
const authorized = { Authorization: `Bearer ${token}` };

async function fixture(t: TestContext, options: Parameters<typeof createHub>[0] = {}) {
  const hub = createHub(options);
  t.after(() => hub.close());
  hub.server.listen(0, '127.0.0.1');
  await once(hub.server, 'listening');
  const address = hub.server.address();
  assert(address && typeof address !== 'string');
  const origin = `http://127.0.0.1:${address.port}`;
  async function http(path: string, status = 200, body?: unknown) {
    const response = await fetch(origin + path, {
      method: body === undefined ? 'GET' : 'POST',
      headers: { ...(options?.token ? { Authorization: `Bearer ${options.token}` } : {}), 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(3000),
    });
    const result = await response.json();
    assert.equal(response.status, status, JSON.stringify(result));
    return result;
  }

  async function untilEvent(jobId: string, predicate: (event: HubEvent) => boolean): Promise<HubEvent> {
    for (let attempt = 0; attempt < 400; attempt += 1) {
      const match = [...hub.repository.eventsAfter(0, undefined, jobId)].find(({ event }) => predicate(event));
      if (match) return match.event;
      await delay(5);
    }
    assert.fail(`Timed out waiting for ${jobId}`);
  }
  return { ...hub, origin, http, untilEvent,
    session: (body: unknown = {}) => http('/api/v1/sessions', 201, body),
    done: (jobId: string) => untilEvent(jobId, (event) => event.kind === 'jobCompleted' ||
      (event.kind === 'jobError' && (event.payload as { recoverable: boolean }).recoverable === false)),
  };
}

function upgrade(origin: string, path: string, headers: Record<string, string> = {}) {
  return new Promise<{ status: number; protocol?: string }>((resolve, reject) => {
    const req = request(origin + path, { headers: {
      Connection: 'Upgrade', Upgrade: 'websocket', 'Sec-WebSocket-Version': '13',
      'Sec-WebSocket-Key': Buffer.alloc(16, 42).toString('base64'), ...headers,
    }, signal: AbortSignal.timeout(3000) });
    req.on('error', reject);
    req.on('response', (res) => {
      res.resume();
      resolve({ status: res.statusCode ?? 0 });
    });
    req.on('upgrade', (res, socket) => {
      socket.end();
      resolve({ status: res.statusCode ?? 0, protocol: res.headers['sec-websocket-protocol'] });
    });
    req.end();
  });
}

test('all HTTP APIs require the configured bearer and WebSocket accepts each handshake credential', async (t) => {
  const { origin } = await fixture(t, { token });
  for (const path of ['/api/v1/health', '/api/v1/state', '/api/v1/stream', rdmaTelemetry, gamingFlag]) {
    for (const headers of [{}, { Authorization: 'Bearer wrong' }]) {
      const response = await fetch(origin + path, { headers });
      assert.equal(response.status, 401);
      assert.equal(response.headers.get('www-authenticate'), 'Bearer');
      await response.body?.cancel();
    }
    const response = await fetch(origin + path, { headers: authorized });
    assert.equal(response.status, 200);
    await response.body?.cancel();
  }
  assert.equal((await upgrade(origin, '/api/v1/ws', authorized)).status, 101);
  assert.equal((await upgrade(origin, '/ws/v1/live', authorized)).status, 101);
  assert.deepEqual(await upgrade(origin, '/api/v1/ws', { 'Sec-WebSocket-Protocol': `alena.v1, bearer.${token}` }),
    { status: 101, protocol: 'alena.v1' });
  assert.equal((await upgrade(origin, `/api/v1/ws?token=${encodeURIComponent(token)}`)).status, 101);
  assert.equal((await upgrade(origin, '/api/v1/ws')).status, 401);
  assert.equal((await upgrade(origin, '/api/v1/ws?token=wrong', { Authorization: 'Bearer wrong' })).status, 401);
  assert.equal((await upgrade(origin, '/api/v1/ws', { 'Sec-WebSocket-Protocol': 'alena.v1, bearer.wrong' })).status, 401);
  assert.equal((await upgrade(origin, '/api/v1/ws', { 'Sec-WebSocket-Protocol': `bearer.${token}` })).status, 401);
});

test('loopback without a token is open and CLI network binds require a token', async (t) => {
  const hub = await fixture(t, { token: '' });
  await hub.http('/api/v1/health');
  assert.equal((await upgrade(hub.origin, '/api/v1/ws')).status, 101);
  const result = spawnSync(process.execPath, ['src/server.ts', '--host', '0.0.0.0', '--port', '0', '--db', ':memory:'],
    { cwd: new URL('..', import.meta.url), env: { ...process.env, ALENA_HUB_TOKEN: '' }, timeout: 3000, encoding: 'utf8' });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /ALENA_HUB_TOKEN is required/);
});

test('RDMA stores both peer locks, releases them as a unit, and permits Local-Only reasoning', async (t) => {
  const worker: Worker = { async *run(req) {
    assert.equal(req.localOnly, true);
    assert.equal(req.route.nodeId, rdma);
    yield { kind: 'token', seq: 1, text: 'local cluster answer' };
  } };
  const hub = await fixture(t, { workers: new Map([[rdma, worker], [cloud, worker]]) });
  const a = await hub.session({ localOnly: true, presetId: 'preset_rdma_council' });
  const b = await hub.session();
  const selection = { nodeIds: [rdma], engineIds: [] };
  assert.throws(() => hub.leases.acquire(a.id, { nodeIds: [], engineIds: [cloud] }), /Local-Only/);
  for (const id of [studio, m5]) {
    hub.leases.acquire(b.id, { nodeIds: [id], engineIds: [] });
    assert.throws(() => hub.leases.acquire(a.id, selection), /busy/);
    assert.equal(hub.leases.snapshot().nodes[rdma], null);
    hub.leases.release(b.id, id);
  }
  hub.leases.acquire(a.id, selection);
  for (const id of [rdma, studio, m5]) {
    assert.equal(hub.leases.snapshot().nodes[id], a.id);
    assert.throws(() => hub.leases.acquire(b.id, { nodeIds: [id], engineIds: [] }), /busy/);
  }
  assert.throws(() => hub.leases.acquire(a.id, { nodeIds: [studio], engineIds: [] }), /RDMA peer/);
  assert.deepEqual((await hub.http(rdmaTelemetry)).lockedPeerNodeIds, [studio, m5]);
  hub.leases.release(a.id, m5);
  for (const id of [rdma, studio, m5]) assert.equal(hub.leases.snapshot().nodes[id], null);
  const turn = await hub.http(sessionPath(a.id, 'messages'), 202, { prompt: 'Keep private' });
  assert.equal((await hub.done(turn.jobId)).kind, 'jobCompleted');
});

test('Soft Pause checkpoints both running peers before transfer, and Hard Swap aborts immediately', async (t) => {
  const modes: string[] = [];
  for (const mode of ['softPause', 'hardSwap'] as const) {
    const checkpoint = Promise.withResolvers<void>();
    const stopped: string[] = [];
    const resumed: number[] = [];
    const modelOps: string[] = [];
    const peer: Worker = {
      async *run(req, signal) {
        resumed.push(req.resumeAfter);
        if (req.resumeAfter) {
          yield { kind: 'token', seq: req.resumeAfter + 1, text: ' continued' };
          return;
        }
        yield { kind: 'token', seq: 1, text: 'initial' };
        try {
          await Promise.race([checkpoint.promise, delay(30_000, undefined, { signal })]);
          signal.throwIfAborted();
          yield { kind: 'token', seq: 2, text: ' checkpoint' };
          await delay(30_000, undefined, { signal });
        } finally { stopped.push(req.sessionId); }
      },
      async setModel(action) { modelOps.push(action); },
    };
    const cluster: Worker = { async *run() {}, async setModel(action) {
      assert.equal(stopped.length, 2);
      modelOps.push(`rdma:${action}`);
    } };
    const hub = await fixture(t, { workers: new Map([[studio, peer], [m5, peer], [rdma, cluster]]) });
    const owners = await Promise.all([studio, m5].map((id) => hub.session({ selectedNodeIds: [id] })));
    const successor = await hub.session({ localOnly: true });
    const turns = await Promise.all(owners.map((owner) => hub.http(sessionPath(owner.id, 'messages'), 202, { prompt: 'Run' })));
    await Promise.all(turns.map((turn) => hub.untilEvent(turn.jobId, (event) => event.kind === 'token')));
    await hub.http(swap, 404, { sessionId: successor.id, mode, modelId: 'missing' });
    assert.deepEqual(hub.leases.snapshot().nodes[studio], owners[0].id);
    const swapping = hub.http(swap, 200, { sessionId: successor.id, mode, modelId: 'deepseek-r1-70b-q4' });
    if (mode === 'softPause') {
      // The pending swap holds banked leases while waiting for the in-flight frames.
      await delay(25);
      assert.equal(hub.leases.snapshot().nodes[m5], owners[1].id);
      checkpoint.resolve();
    }
    await swapping;
    assert.equal(stopped.length, 2);
    assert.deepEqual(modelOps.slice(-3), ['unload', 'unload', 'rdma:swap']);
    for (const id of [rdma, studio, m5]) assert.equal(hub.leases.snapshot().nodes[id], successor.id);
    for (const [index, turn] of turns.entries()) {
      const job = hub.repository.job(turn.jobId);
      assert.equal(job.status, 'paused');
      assert.equal(job.steps[0].cursor, mode === 'softPause' ? 2 : 1);
      const pause = await hub.untilEvent(turn.jobId, (event) => event.kind === 'jobPaused');
      assert.deepEqual(pause.payload, { mode: mode === 'softPause' ? 'soft' : 'hard', swappedTo: successor.id });
      assert.equal(hub.repository.session(owners[index].id).status, 'paused');
    }
    hub.leases.release(successor.id, rdma);
    await hub.http(sessionPath(owners[0].id, 'resume'), 200, {});
    assert.equal((await hub.done(turns[0].jobId)).kind, 'jobCompleted');
    assert.equal(resumed.at(-1), mode === 'softPause' ? 2 : 1);
    modes.push(mode);
  }
  assert.equal(modes.length, 2);
});

test('RDMA adapts split OpenAI SSE, publishes live measurements, and unloads only after idle expiry', async (t) => {
  let ms = Date.parse('2026-12-21T21:00:00Z');
  const finish = Promise.withResolvers<void>();
  const modelControls: [string, string | null][] = [];
  const sent: { pathname: string; body: any }[] = [];
  const mockFetch: typeof fetch = async (url, init) => {
    sent.push({ pathname: new URL(String(url)).pathname, body: JSON.parse(String(init?.body)) });
    const first = Buffer.from('data: ' + JSON.stringify({
      choices: [{ delta: { reasoning_content: 'Plan 🧠', content: 'Answer ' } }],
      rdmaTelemetry: { tb5LinkState: 'degraded', tb5BandwidthGbps: 44, studioMemoryUsedGB: 22, m5ProMemoryUsedGB: 36, tokensPerSec: 29 },
    }) + '\r\n\r\n');
    const split = first.indexOf(Buffer.from('🧠')) + 1;
    return new Response(new ReadableStream({
      async start(controller) {
        controller.enqueue(first.subarray(0, split));
        controller.enqueue(first.subarray(split));
        const signal = init?.signal;
        if (signal?.aborted) return;
        const abort = () => finish.resolve();
        signal?.addEventListener('abort', abort, { once: true });
        await finish.promise;
        signal?.removeEventListener('abort', abort);
        if (signal?.aborted) return;
        controller.enqueue(Buffer.from('data: {"choices":[{"delta":{"content":"done"},"finish_reason":"stop"}],"usage":{"prompt_tokens":12,"completion_tokens":7}}\n\ndata: [DONE]\n\n'));
        controller.close();
      },
    }));
  };
  const hub = await fixture(t, { clock: () => new Date(ms), rdma: {
    endpoint: 'http://test.invalid/v1/chat/completions', fetch: mockFetch,
    async controlModel(action, id) { modelControls.push([action, id]); },
  } });
  const session = await hub.session({ localOnly: true, presetId: 'preset_rdma_council' });
  hub.leases.setPolicy(rdma, 1);
  const turn = await hub.http(sessionPath(session.id, 'messages'), 202, { prompt: 'Think locally' });
  const event = await hub.untilEvent(turn.jobId, (event) => event.kind === 'nodeTelemetry');
  const live = await hub.http(rdmaTelemetry);
  assert.deepEqual(event.payload, live);
  assert.equal(live.combinedTotalMemoryGB, 100);
  assert.equal(live.combinedFreeMemoryGB, 42);
  assert.equal(live.exclusiveLeaseSessionId, session.id);
  assert.deepEqual(live.lockedPeerNodeIds, [studio, m5]);
  assert.equal(live.tokensPerSec, 29);
  assert.equal(live.tb5LinkState, 'degraded');
  assert.equal(live.tb5BandwidthGbps, 44);
  assert.equal(live.autoUnloadRemainingSeconds, null);
  assert.deepEqual(await hub.leases.autoUnloadIdleModels(), []);
  finish.resolve();
  assert.equal((await hub.done(turn.jobId)).kind, 'jobCompleted');
  const output = hub.repository.message(turn.messageId);
  assert.deepEqual(output.blocks.map((block) => block.text), ['Plan 🧠', 'Answer done']);
  assert.equal(hub.repository.ledger(session.id).outputTokens, 7);
  assert.equal(sent[0].pathname, '/v1/chat/completions');
  assert.equal(sent[0].body.stream, true);
  assert.deepEqual(sent[0].body.messages.at(-1), { role: 'user', content: 'Think locally' });
  assert.equal((await hub.http(rdmaTelemetry)).autoUnloadRemainingSeconds, 60);
  ms += 40_000;
  assert.equal((await hub.http(rdmaTelemetry)).autoUnloadRemainingSeconds, 20);
  assert.deepEqual(await hub.leases.autoUnloadIdleModels(), []);
  ms += 20_000;
  assert.equal((await hub.leases.autoUnloadIdleModels())[0].id, rdma);
  const unloaded = await hub.http(rdmaTelemetry);
  assert.equal(unloaded.loadedModelId, null);
  assert.equal(unloaded.combinedFreeMemoryGB, 100);
  assert.deepEqual(modelControls, [['load', 'deepseek-r1-70b-q4'], ['unload', null]]);
});

function progressFrame(req: WorkerRequest, step: number, vramUsedGB = 10) {
  const kind = req.mediaForge?.kind ?? 'image';
  const artifactId = `art_${req.jobId}`;
  return {
    kind: 'artifactProgress' as const, seq: step, block: { id: artifactId, artifactId, kind },
    progress: { step, totalSteps: 3, etaSeconds: 3 - step, vramUsedGB,
      previewUrl: null, previewDataBase64: Buffer.from(`preview-${step}`).toString('base64') } as MediaForgeProgress,
  };
}

function readyFrame(req: WorkerRequest) {
  const kind = req.mediaForge?.kind ?? 'image';
  const artifactId = `art_${req.jobId}`;
  const mime = { image: 'image/png', video: 'video/mp4', audio: 'audio/wav' };
  return {
    kind: 'artifactReady' as const, seq: 4, block: { id: artifactId, artifactId, kind, mimeType: mime[kind],
      sourceNodeUrl: `http://test.invalid/${artifactId}`, previewUrl: 'http://test.invalid/final-preview' },
  };
}

async function replaySSE(origin: string, jobId: string, cursor: string) {
  const response = await fetch(`${origin}/api/v1/stream?jobId=${jobId}`, { headers: { 'Last-Event-ID': cursor }, signal: AbortSignal.timeout(3000) });
  assert.equal(response.status, 200);
  assert(response.body);
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let data = '';
  try {
    while (!data.includes('event: jobCompleted')) {
      const chunk = await reader.read();
      assert(!chunk.done);
      data += decoder.decode(chunk.value, { stream: true });
    }
    return [...data.matchAll(/^data: (.+)$/gm)].map((match) => JSON.parse(match[1]) as HubEvent);
  } finally { await reader.cancel(); }
}

async function replayWebSocket(origin: string, jobId: string, cursor: string) {
  const url = new URL(`/api/v1/ws?jobId=${jobId}&lastEventId=${cursor}`, origin);
  url.protocol = 'ws:';
  const socket = new WebSocket(url);
  try {
    return await new Promise<HubEvent[]>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('WebSocket replay timed out')), 3000);
      const events: HubEvent[] = [];
      socket.addEventListener('message', (message) => {
        const entry = JSON.parse(message.data);
        if (entry.type !== 'event') return;
        events.push(entry.event);
        if (entry.event.kind === 'jobCompleted') { clearTimeout(timer); resolve(events); }
      });
      socket.addEventListener('error', () => { clearTimeout(timer); reject(new Error('WebSocket replay failed')); }, { once: true });
    });
  } finally { socket.close(); }
}

test('Media Forge streams and persists image, video, and audio with resumable SSE and WebSocket events', async (t) => {
  const calls: WorkerRequest[] = [];
  const backend: Worker = { async *run(req) {
    calls.push(req);
    assert.equal(req.vramLimitGB, 12);
    for (let step = 1; step <= 3; step += 1) yield progressFrame(req, step);
    yield readyFrame(req);
  } };
  const hub = await fixture(t, { rogster: { backend, gamingState: () => false } });
  const session = await hub.session({ localOnly: true, mode: 'race' });
  await hub.http(sessionPath(session.id, 'forge'), 400, { prompt: 'Wrong kind', kind: 'text' });
  await hub.http(sessionPath(session.id, 'forge'), 400, { sessionId: 'wrong', prompt: 'Mismatch', kind: 'image' });
  await hub.http(sessionPath(session.id, 'forge'), 400, { prompt: 'Wrong model', kind: 'audio', modelId: 'flux-schnell-q4' });
  for (const kind of ['image', 'video', 'audio'] as MediaForgeKind[]) {
    const form = { kind, prompt: `Forge ${kind}`, sessionId: session.id, aspectRatio: '16:9', durationSeconds: 8, voicePreset: 'studio_neutral' };
    const turn = await hub.http(sessionPath(session.id, 'forge'), 202, form);
    assert.equal((await hub.done(turn.jobId)).kind, 'jobCompleted');
    assert.deepEqual(calls.at(-1)?.mediaForge, form);
    const first = await hub.untilEvent(turn.jobId, (event) => event.kind === 'artifactProgress');
    const cursor = `${turn.jobId}:${first.seq}`;
    const [sse, ws] = await Promise.all([replaySSE(hub.origin, turn.jobId, cursor), replayWebSocket(hub.origin, turn.jobId, cursor)]);
    assert.deepEqual(sse, ws);
    const payloads = [first, ...sse.filter((event) => event.kind === 'artifactProgress')].map((event) => event.payload as MediaForgeProgress);
    assert.deepEqual(payloads.map((p) => [p.kind, p.step, p.progress, p.vramTotalGB, p.pausedForGaming]),
      [1, 2, 3].map((step) => [kind, step, step / 3, 12, false]));
    assert.equal(payloads[0].previewDataBase64, Buffer.from('preview-1').toString('base64'));
    const ready = sse.find((event) => event.kind === 'artifactReady')?.payload as { block: any };
    assert.deepEqual(ready.block, hub.repository.message(turn.messageId).blocks[0]);
    assert.equal(ready.block.sourceNodeId, rogster);
    assert.equal(ready.block.progress, 1);
    assert.equal(ready.block.artifactId, payloads[0].artifactId);
  }
});

test('GAMING.flag pauses an active render, frees its model, and resumes at the last step', async (t) => {
  const directory = await mkdtemp(join(tmpdir(), 'alena-gaming-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const path = join(directory, 'GAMING.flag');
  let ms = Date.parse('2026-12-21T21:00:00Z');
  const resumes: number[] = [];
  const models: string[] = [];
  const backend: Worker = {
    async setModel(action) { models.push(action); },
    async *run(req, signal) {
      resumes.push(req.resumeAfter);
      if (!req.resumeAfter) {
        yield progressFrame(req, 1);
        await delay(30_000, undefined, { signal });
      }
      yield progressFrame(req, 2);
      yield progressFrame(req, 3);
      yield readyFrame(req);
    },
  };
  const hub = await fixture(t, { rogster: { backend, flagPath: path, pollIntervalMs: 10 }, clock: () => new Date(ms) });
  hub.leases.setPolicy(rogster, 1);
  const owner = await hub.session();
  const turn = await hub.http(sessionPath(owner.id, 'forge'), 202, { prompt: 'Render a clip', kind: 'video' });
  await hub.untilEvent(turn.jobId, (event) => event.kind === 'artifactProgress');
  await writeFile(path, '');
  const paused = await hub.untilEvent(turn.jobId, (event) => event.kind === 'jobPaused');
  const status = await hub.http(gamingFlag);
  assert.deepEqual(status.pausedJobIds, [turn.jobId]);
  assert.equal(status.source, 'flagFile');
  assert.equal(status.active, true);
  assert.match(status.bannerText, /paused while .* gaming/);
  assert.equal((paused.payload as typeof status).bannerText, status.bannerText);
  const pausedFrame = await hub.untilEvent(turn.jobId, (event) => event.kind === 'artifactProgress' &&
    (event.payload as MediaForgeProgress).pausedForGaming);
  assert.equal((pausedFrame.payload as MediaForgeProgress).step, 1);
  assert.equal((await hub.http(`/api/v1/jobs/${turn.jobId}`)).status, 'paused');
  assert.equal(hub.repository.node(rogster).loadedModelId, null);
  assert.equal(hub.repository.node(rogster).freeMemoryGB, 12);
  assert.equal((await hub.http(gamingFlag, 200, { active: false })).active, true);
  const second = await hub.session();
  await hub.http(sessionPath(second.id, 'forge'), 409, { prompt: 'Busy', kind: 'image' });
  await rm(path);
  assert.equal((await hub.done(turn.jobId)).kind, 'jobCompleted');
  assert.deepEqual(resumes, [0, 1]);
  assert.deepEqual(models, ['load', 'unload', 'load']);
  assert.equal((await hub.http(gamingFlag)).active, false);
  assert.deepEqual((await hub.http(gamingFlag)).pausedJobIds, []);
  const frames = await replaySSE(hub.origin, turn.jobId, `${turn.jobId}:${pausedFrame.seq}`);
  assert.deepEqual(frames.filter((e) => e.kind === 'artifactProgress').map((e) => (e.payload as MediaForgeProgress).step), [2, 3]);
  assert.deepEqual(await hub.leases.autoUnloadIdleModels(), []);
  ms += 60_000;
  assert.equal((await hub.leases.autoUnloadIdleModels())[0].freeMemoryGB, 12);
  assert.deepEqual(models, ['load', 'unload', 'load', 'unload']);
  assert.equal((await hub.http(gamingFlag, 200, { active: true })).source, 'manual');
  assert.equal((await hub.http(gamingFlag)).active, true);
  assert.equal((await hub.http(gamingFlag, 200, { active: false })).bannerText, null);
});

test('Media Forge rejects over-budget model allocations and progress reports', async (t) => {
  const backend: Worker = { async *run(req) { yield progressFrame(req, 1, 12.1); } };
  const hub = await fixture(t, { rogster: { backend, gamingState: () => false } });
  const node = hub.repository.node(rogster);
  hub.repository.saveNode({ ...node, availableModels: [...node.availableModels,
    { id: 'oversized', name: 'Oversized', capabilities: ['image'], memoryGB: 13, cachedOnDisk: true }] });
  const session = await hub.session();
  for (const modelId of ['oversized', 'rogster-media-forge']) {
    const turn = await hub.http(sessionPath(session.id, 'forge'), 202, { prompt: 'Stay within budget', kind: 'image', modelId });
    assert.equal((await hub.done(turn.jobId)).kind, 'jobError');
    assert.equal([...hub.repository.eventsAfter(0, undefined, turn.jobId)].some(({ event }) => event.kind === 'artifactProgress'), false);
    assert.equal(hub.leases.snapshot().nodes[rogster], null);
    assert.equal(hub.repository.node(rogster).freeMemoryGB, 12);
  }
});
