import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import type { TestContext } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { HubRepository, isChinaPeakHours } from '../src/db.ts';
import { createHub } from '../src/server.ts';
import type { HubEvent } from '../src/types.ts';
import { HttpWorker } from '../src/workers.ts';
import type { Worker, WorkerRequest } from '../src/workers.ts';

const studio = 'node_studio';
const m5 = 'node_m5pro';
const rdma = 'node_rdma';
const rogster = 'node_rogster';
const cloud = 'eng_codex_plus';
const deepseek = 'eng_deepseek_flash';
const sessionPath = (id: string, action = '') => `/api/v1/sessions/${id}${action ? `/${action}` : ''}`;
const usage = { inputTokens: 7, outputTokens: 3, tokensPerSec: 12, mediaRenderSeconds: 0, estimatedCostUsd: 0.02 };

function chat(label = 'answer', requests: WorkerRequest[] = []): Worker {
  return {
    async *run(request) {
      requests.push(request);
      yield { kind: 'token', seq: request.resumeAfter + 1, text: `${label} ${request.step.id}` };
      yield { kind: 'usage', seq: request.resumeAfter + 2, usage };
    },
  };
}

async function fixture(t: TestContext, options: Parameters<typeof createHub>[0] = {}) {
  const hub = createHub(options);
  t.after(() => hub.close());
  hub.server.listen(0, '127.0.0.1');
  await once(hub.server, 'listening');
  const address = hub.server.address();
  assert(address && typeof address !== 'string');
  const origin = `http://127.0.0.1:${address.port}`;
  async function http(method: string, path: string, status: number, input?: unknown, headers?: HeadersInit) {
    const requestHeaders = new Headers(headers);
    if (input !== undefined) requestHeaders.set('Content-Type', 'application/json');
    if (options?.token && !requestHeaders.has('Authorization')) requestHeaders.set('Authorization', `Bearer ${options.token}`);
    const response = await fetch(`${origin}${path}`, {
      method, headers: requestHeaders, body: input === undefined ? undefined : JSON.stringify(input), signal: AbortSignal.timeout(5000),
    });
    const body = status === 204 ? undefined : await response.json();
    assert.equal(response.status, status, `${method} ${path} ${JSON.stringify(body)}`);
    return body;
  }
  return { ...hub, origin, http };
}

type Fixture = Awaited<ReturnType<typeof fixture>>;
async function sse(hub: Fixture, query = '', cursor?: string) {
  const controller = new AbortController();
  const headers = cursor ? { 'Last-Event-ID': cursor } : {};
  const response = await fetch(`${hub.origin}/api/v1/stream${query}`, { headers,
    signal: AbortSignal.any([controller.signal, AbortSignal.timeout(5000)]),
  });
  assert.equal(response.status, 200);
  assert.match(response.headers.get('content-type')!, /^text\/event-stream/);
  const reader = response.body!.getReader();
  const decoder = new TextDecoder();
  let pending = '';
  return {
    close() { controller.abort(); },
    async next(predicate: (event: HubEvent) => boolean = () => true): Promise<HubEvent> {
      for (;;) {
        const split = pending.indexOf('\n\n');
        if (split === -1) {
          const { value, done } = await reader.read();
          assert(!done, 'SSE stream ended unexpectedly');
          pending += decoder.decode(value, { stream: true });
          continue;
        }
        const frame = pending.slice(0, split);
        pending = pending.slice(split + 2);
        const data = frame.split('\n').find((line) => line.startsWith('data: '));
        if (!data) continue;
        const event = JSON.parse(data.slice(6)) as HubEvent;
        assert.match(frame, new RegExp(`^id: ${event.jobId}:${event.seq}\\nevent: ${event.kind}\\n`));
        if (predicate(event)) return event;
      }
    },
  };
}

async function end(hub: Fixture, jobId: string, kind: 'jobCompleted' | 'jobError' = 'jobCompleted') {
  const stream = await sse(hub, `?jobId=${jobId}`);
  try {
    const terminal = await stream.next((event) =>
      event.kind === 'jobCompleted' || (event.kind === 'jobError' && objectPayload(event).recoverable === false));
    assert.equal(terminal.kind, kind, JSON.stringify(terminal.payload));
    return terminal;
  } finally { stream.close(); }
}

function objectPayload(event: HubEvent): Record<string, any> { return event.payload as Record<string, any>; }

async function websocket(hub: Fixture, t: TestContext, sessionId?: string) {
  const url = new URL('/ws/v1/live', hub.origin);
  url.protocol = 'ws:';
  if (sessionId) url.searchParams.set('sessionId', sessionId);
  const socket = new WebSocket(url);
  const messages: any[] = [];
  let wake: (() => void) | undefined;
  socket.addEventListener('message', (event) => { messages.push(JSON.parse(event.data)); wake?.(); });
  await Promise.race([once(socket, 'open'), delay(4000, undefined, { ref: false }).then(() => assert.fail('WebSocket did not open'))]);
  t.after(() => socket.close());
  return {
    send: (input: unknown) => socket.send(JSON.stringify(input)),
    async next(predicate: (message: any) => boolean) {
      for (;;) {
        const index = messages.findIndex(predicate);
        if (index !== -1) return messages.splice(index, 1)[0];
        await Promise.race([new Promise<void>((resolve) => { wake = resolve; }),
          delay(4000, undefined, { ref: false }).then(() => assert.fail('WebSocket message was not received'))]);
      }
    },
  };
}

test('health, seeded state, session validation, presets and blueprints', async (t) => {
  const hub = await fixture(t);
  const { http } = hub;
  assert.deepEqual(await http('GET', '/api/v1/health', 200), { ok: true, version: 1 });
  const state = await http('GET', '/api/v1/state', 200);
  assert.deepEqual(state.nodes.map((node: any) => [node.id, node.totalMemoryGB]), [
    [studio, 36], [m5, 64], [rdma, 100], [rogster, 12], ['node_m1', 8], ['node_ipad', 8], ['node_duo', 8],
  ]);
  assert.equal(state.nodes[0].memoryBandwidthGBps, 460);
  assert.equal(state.nodes[2].rdmaSubnet, '10.77.77.x');
  assert(state.nodes.every((node: any) => node.availableModels.length && state.leases.nodes[node.id] === null));
  assert.deepEqual(state.engines.map((engine: any) => engine.id), [cloud, 'eng_codex_biz1', 'eng_codex_biz2', 'eng_claude_code', deepseek, 'eng_agy', 'eng_grok_build']);
  assert(state.engines.every((engine: any) => engine.localOnlyBlocked && state.leases.engines[engine.id] === null));
  assert.deepEqual(state.blueprints.map((item: any) => item.name), ['App Sprint', 'Media Lab', 'Private Think', 'RDMA Deep Council']);
  assert.equal((await http('GET', '/api/v1/blueprints', 200)).length, 4);
  assert.equal((await http('GET', '/api/v1/blueprints/bp_media_lab', 200)).presetId, 'preset_media_forge');
  assert.equal((await http('GET', '/api/v1/presets', 200)).length, 5);
  assert.equal((await http('GET', '/api/v1/presets/preset_council', 200)).steps.length, 3);
  const privateSession = await http('POST', '/api/v1/sessions', 201, { blueprintId: 'bp_private_think' });
  assert.equal(privateSession.localOnly, true);
  assert.equal(privateSession.title, 'Private Think');
  await http('PATCH', sessionPath(privateSession.id), 403, { localOnly: false });
  await http('POST', '/api/v1/sessions', 403, { localOnly: true, selectedEngineIds: [cloud] });
  await http('POST', '/api/v1/sessions', 404, { selectedNodeIds: ['unknown'] });
  await http('POST', '/api/v1/sessions', 400, { mode: 'unexpected' });
  await http('POST', `/api/v1/nodes/${studio}/model`, 503, { action: 'load', modelId: 'qwen3-32b-q4' });
  const app = await http('POST', '/api/v1/sessions', 201, { blueprintId: 'bp_app_sprint' });
  const revised = await http('PATCH', sessionPath(app.id), 200, { title: 'Alena Sprint', status: 'archived' });
  assert.equal(revised.title, 'Alena Sprint');
  assert.equal((await http('GET', sessionPath(app.id), 200)).status, 'archived');
  assert.equal((await http('GET', '/api/v1/sessions', 200)).length, 2);
  await http('POST', sessionPath(app.id, 'resume'), 409, {});
  await http('GET', '/api/v1/nope', 404);
});

test('auth, origin handling, and JSON validation', async (t) => {
  const hub = await fixture(t, { token: 'sample-bearer-token' });
  await hub.http('GET', '/api/v1/state', 401, undefined, { Authorization: 'Bearer invalid' });
  await hub.http('GET', '/api/v1/state', 403, undefined, { Origin: 'https://example.invalid' });
  await hub.http('GET', '/api/v1/state', 200);
  const response = await fetch(`${hub.origin}/api/v1/sessions`, { method: 'POST', headers: {
    Authorization: 'Bearer sample-bearer-token', 'Content-Type': 'application/json',
  }, body: '{' });
  assert.equal(response.status, 400);
  await response.body?.cancel();
});

test('single turns store memory/style provenance, replay exactly, and fork from any branch point', async (t) => {
  const requests: WorkerRequest[] = [];
  const hub = await fixture(t, { workers: new Map([[studio, chat('Studio', requests)]]) });
  const { http } = hub;
  const session = await http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio] });
  const second = await http('POST', '/api/v1/sessions', 201, {});
  const memory = await http('POST', '/api/v1/memories', 201, { content: 'Use Swift', scope: 'appDev', confidence: 0.2, pinned: true });
  await http('POST', '/api/v1/memories', 201, { content: 'Personal detail', scope: 'personal' });
  await http('PATCH', '/api/v1/style-profile', 200, { brevity: 'concise', directness: 0.9, preferTables: true, preferCodeFirst: true, toneNotes: ['Plain English'] });
  const turn = await http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'Build it', memoryScope: 'appDev' });
  const completed = await end(hub, turn.jobId);
  assert.equal((await http('GET', `/api/v1/jobs/${turn.jobId}`, 200)).status, 'completed');
  const stream = await sse(hub, `?sessionId=${session.id}`);
  const first = await stream.next((event) => event.kind === 'token');
  stream.close();
  assert.equal(first.seq, 1);
  const reconnected = await sse(hub, `?sessionId=${session.id}`, `${first.jobId}:${first.seq}`);
  assert.deepEqual(await reconnected.next((event) => event.jobId === turn.jobId), completed);
  reconnected.close();
  await http('GET', '/api/v1/stream', 400, undefined, { 'Last-Event-ID': 'bogus' });
  await http('GET', '/api/v1/stream', 400, undefined, { 'Last-Event-ID': 'missing:1' });
  const original = (await http('GET', sessionPath(session.id, 'messages'), 200)).at(-1);
  assert.equal(original.parentId, turn.message.id);
  assert.equal(original.blocks[0].text, 'Studio answer');
  assert.deepEqual(original.provenance.injectedMemoryIds, [memory.id]);
  assert.deepEqual(requests[0].memories, [{ id: memory.id, content: 'Use Swift' }]);
  assert.match(requests[0].styleInstruction, /concise.*0\.9/s);
  assert.match(requests[0].styleInstruction, /tables.*code.*Plain English/s);
  await http('POST', sessionPath(second.id, 'fork'), 404, { fromMessageId: original.id, presetId: 'preset_rdma_council' });
  const fork = await http('POST', sessionPath(session.id, 'fork'), 202, { fromMessageId: turn.message.id, presetId: 'preset_rdma_council' });
  await end(hub, fork.jobId);
  const follow = await http('POST', sessionPath(session.id, 'fork'), 202, { fromMessageId: original.id, presetId: 'preset_daily_brain' });
  await end(hub, follow.jobId);
  const messages = await http('GET', sessionPath(session.id, 'messages'), 200);
  assert.deepEqual(messages.map((message: any) => message.parentId), [null, turn.message.id, turn.message.id, original.id]);
  assert.equal(messages[2].branchLabel, 'RDMA Heavy Reasoning');
  assert.equal(requests[1].localOnly, true);
  assert.deepEqual(requests[2].history.map((message) => message.id), [turn.message.id, original.id]);
  await http('PATCH', sessionPath(session.id), 200, { activeLeafMessageId: original.id });
  assert.equal((await http('GET', sessionPath(session.id), 200)).activeLeafMessageId, original.id);
  const ledger = await http('GET', sessionPath(session.id, 'ledger'), 200);
  assert.equal(ledger.inputTokens, 21);
  assert.equal(ledger.avgTokensPerSec, 12);
  assert.equal(ledger.byParticipant[studio].outputTokens, 9);
  assert.equal(ledger.estimatedCostUsd, 0.06);
  const suggestions = await http('GET', '/api/v1/suggestions', 200);
  assert(suggestions.some((item: any) => item.title === 'Compare the branches'));
  const dismiss = `/api/v1/suggestions/${suggestions[0].id}/dismiss`;
  assert.equal((await http('GET', dismiss, 200)).dismissed, false);
  assert.equal((await http('POST', dismiss, 200, {})).dismissed, true);
  assert.equal((await http('GET', dismiss, 200)).dismissed, true);
});

test('interleaved SSE jobs resume in global insertion order and can be scoped', async (t) => {
  const hub = await fixture(t);
  const a = await hub.http('POST', '/api/v1/sessions', 201, {});
  const b = await hub.http('POST', '/api/v1/sessions', 201, {});
  const event = (jobId: string, sessionId: string, text: string) => hub.events.emit(jobId, sessionId, null, 'token', { text });
  const cursor = event('job_a', a.id, 'a1');
  const interleaved = [event('job_b', b.id, 'b1'), event('job_a', a.id, 'a2'), event('job_b', b.id, 'b2')];
  const all = await sse(hub, '', `${cursor.jobId}:${cursor.seq}`);
  const onlyA = await sse(hub, `?sessionId=${a.id}`, `${cursor.jobId}:${cursor.seq}`);
  try {
    for (const expected of interleaved) assert.deepEqual(await all.next(), expected);
    assert.deepEqual(await onlyA.next(), interleaved[1]);
    const live = event('job_a', a.id, 'a3');
    assert.deepEqual(await all.next(), live);
    assert.deepEqual(await onlyA.next(), live);
  } finally { all.close(); onlyA.close(); }
});

test('soft pause checkpoints an active worker and releases leases; hard swap pauses its owner and resume degrades', async (t) => {
  const calls: WorkerRequest[] = [];
  const worker: Worker = {
    async *run(request, signal) {
      calls.push(request);
      if (!request.resumeAfter) {
        yield { kind: 'token', seq: 1, text: 'first ' };
        await delay(30_000, undefined, { signal });
      }
      yield { kind: 'token', seq: request.resumeAfter + 1, text: 'second' };
      yield { kind: 'usage', seq: request.resumeAfter + 2, usage };
    },
  };
  const hub = await fixture(t, { workers: new Map([[studio, worker]]) });
  const { http, leases } = hub;
  const a = await http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio], selectedEngineIds: [cloud] });
  const b = await http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio], selectedEngineIds: [cloud] });
  const turn = await http('POST', sessionPath(a.id, 'messages'), 202, { prompt: 'Slow turn' });
  const stream = await sse(hub, `?jobId=${turn.jobId}`);
  try {
    const token = await stream.next((event) => event.kind === 'token');
    assert.throws(() => leases.acquire(b.id, { nodeIds: [studio], engineIds: [] }), /busy/);
    assert.equal((await http('POST', sessionPath(a.id, 'pause'), 200, { mode: 'soft' })).status, 'paused');
    assert.equal(objectPayload(await stream.next()).mode, 'soft');
    assert.equal(leases.snapshot().nodes[studio], null);
    await http('POST', sessionPath(a.id, 'messages'), 409, { prompt: 'Blocked' });
    await http('POST', sessionPath(b.id, 'resume'), 200, {});
    assert.equal(leases.snapshot().engines[cloud], b.id);
    assert.throws(() => leases.acquire(a.id, { nodeIds: [], engineIds: [cloud] }), /paused/);
    const c = await http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio], selectedEngineIds: [cloud] });
    const cResume = await http('POST', sessionPath(c.id, 'resume'), 200, {});
    assert.equal(cResume.leases.unavailable.length, 2);
    const resumed = await http('POST', sessionPath(a.id, 'resume'), 200, { mode: 'hard' });
    assert.equal(resumed.session.status, 'active');
    await end(hub, turn.jobId);
    assert.equal((await http('GET', sessionPath(b.id), 200)).status, 'paused');
    assert.equal(calls[1].resumeAfter, token.seq);
    assert.equal((await http('GET', sessionPath(a.id, 'messages'), 200)).at(-1).blocks[0].text, 'first second');
    assert.equal((await http('GET', sessionPath(a.id, 'ledger'), 200)).outputTokens, 3);
  } finally { stream.close(); }
});

test('RDMA peers and engine leases are exclusive and enforced transactionally', async (t) => {
  const hub = await fixture(t);
  const { http, leases } = hub;
  const a = await http('POST', '/api/v1/sessions', 201, {});
  const b = await http('POST', '/api/v1/sessions', 201, {});
  leases.acquire(a.id, { nodeIds: [rdma], engineIds: [cloud] });
  assert.throws(() => leases.acquire(b.id, { nodeIds: [rogster], engineIds: [cloud] }), /busy/);
  assert.equal(leases.snapshot().nodes[rogster], null);
  assert.throws(() => leases.acquire(b.id, { nodeIds: [m5], engineIds: [] }), /busy/);
  await http('POST', `/api/v1/nodes/${studio}/model`, 409, { action: 'load', modelId: 'qwen3-32b-q4' });
  await http('PATCH', `/api/v1/nodes/${m5}/telemetry`, 200, { rdmaLinkActive: false });
  assert.equal(leases.snapshot().nodes[rdma], null);
  assert.throws(() => leases.acquire(b.id, { nodeIds: [rdma], engineIds: [] }), /RDMA/);
  await http('PATCH', `/api/v1/engines/${cloud}`, 200, { availability: 'offline' });
  assert.equal(leases.snapshot().engines[cloud], null);
  assert.throws(() => leases.acquire(b.id, { nodeIds: [], engineIds: [cloud] }), /offline/);
});

test('hard swap interrupts a streaming owner before assigning its node to another turn', async (t) => {
  let stopped = false;
  const worker: Worker = {
    async *run(request, signal) {
      const isOwner = request.history.at(-1)?.blocks[0].text === 'Owner';
      if (!isOwner) assert.equal(stopped, true);
      yield { kind: 'token', seq: 1, text: isOwner ? 'checkpoint' : 'new owner' };
      if (isOwner) {
        try { await delay(30_000, undefined, { signal }); }
        finally { stopped = true; }
      }
    },
  };
  const hub = await fixture(t, { workers: new Map([[studio, worker]]) });
  const owner = await hub.http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio] });
  const successor = await hub.http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio] });
  const first = await hub.http('POST', sessionPath(owner.id, 'messages'), 202, { prompt: 'Owner' });
  const stream = await sse(hub, `?jobId=${first.jobId}`);
  try {
    assert.equal((await stream.next()).kind, 'token');
    await hub.http('POST', sessionPath(owner.id, 'messages'), 409, { prompt: 'Another turn' });
    const second = await hub.http('POST', sessionPath(successor.id, 'messages'), 202, { prompt: 'Successor', hardSwap: true });
    const paused = await stream.next();
    assert.equal(paused.kind, 'jobPaused');
    assert.deepEqual(paused.payload, { mode: 'hard', swappedTo: successor.id });
    await end(hub, second.jobId);
    assert.equal((await hub.http('GET', `/api/v1/jobs/${first.jobId}`, 200)).status, 'paused');
    assert.equal((await hub.http('GET', sessionPath(owner.id, 'messages'), 200)).at(-1).blocks[0].text, 'checkpoint');
  } finally { stream.close(); }
});

test('Local-Only leases, model routing, and engine selection reject cloud routes', async (t) => {
  const calls: WorkerRequest[] = [];
  const hub = await fixture(t, { workers: new Map([[cloud, chat('Cloud', calls)], [studio, chat('Studio', calls)]]) });
  const { http, leases } = hub;
  const privateSession = await http('POST', '/api/v1/sessions', 201, { localOnly: true });
  await http('PATCH', sessionPath(privateSession.id), 403, { selectedEngineIds: [cloud] });
  assert.throws(() => leases.acquire(privateSession.id, { nodeIds: [], engineIds: [cloud] }), /Local-Only/);
  const only = await http('POST', sessionPath(privateSession.id, 'messages'), 202, { prompt: 'Stay local' });
  await end(hub, only.jobId);
  assert.equal(calls[0].route.nodeId, studio);
  assert.equal(calls[0].localOnly, true);
  const regular = await http('POST', '/api/v1/sessions', 201, { selectedEngineIds: [cloud] });
  await http('POST', sessionPath(regular.id, 'messages'), 403, { prompt: 'Mismatch', presetId: 'preset_rdma_council' });
  const turn = await http('POST', sessionPath(regular.id, 'messages'), 202, { prompt: 'Use Codex' });
  await end(hub, turn.jobId);
  assert.equal(calls[1].route.engineId, cloud);
  assert.equal(calls[1].localOnly, false);
});

test('DeepSeek badge follows weekday Shanghai time, busy priority, and quota resets', async (t) => {
  for (const [value, expected] of [
    ['2026-12-21T00:59:59Z', false], ['2026-12-21T01:00:00Z', true], ['2026-12-21T12:59:59Z', true],
    ['2026-12-21T13:00:00Z', false], ['2026-12-25T01:00:00Z', true], ['2026-12-26T01:00:00Z', false],
    ['2026-07-06T01:00:00Z', true], ['2026-12-23T18:00:00Z', false],
  ] as const) assert.equal(isChinaPeakHours(new Date(value)), expected, value);
  let now = new Date('2026-12-21T02:00:00Z');
  const hub = await fixture(t, { clock: () => now });
  const lookup = async () => (await hub.http('GET', '/api/v1/state', 200)).engines.find((item: any) => item.id === deepseek);
  assert.equal((await lookup()).availability, 'peakHours');
  const session = await hub.http('POST', '/api/v1/sessions', 201, { selectedEngineIds: [deepseek] });
  await hub.http('POST', sessionPath(session.id, 'resume'), 200, {});
  assert.equal((await lookup()).availability, 'busy');
  assert.equal((await lookup()).chinaPeakActive, true);
  await hub.http('POST', sessionPath(session.id, 'pause'), 200, { mode: 'hard' });
  const resetAt = '2026-12-21T13:00:00Z';
  await hub.http('PATCH', `/api/v1/engines/${deepseek}`, 200, { weeklyQuotaPercentUsed: 95, resetAt });
  assert.equal((await lookup()).availability, 'quotaLow');
  now = new Date(resetAt);
  assert.equal((await lookup()).availability, 'free');
  assert.equal((await lookup()).weeklyQuotaPercentUsed, 0);
  await hub.http('PATCH', `/api/v1/engines/${deepseek}`, 200, { availability: 'quotaLow' });
  await hub.http('POST', sessionPath(session.id, 'resume'), 200, {});
  await hub.http('POST', sessionPath(session.id, 'pause'), 200, { mode: 'soft' });
  assert.equal((await lookup()).availability, 'quotaLow');
});

test('node model dropdown validates load, swap, unload, and inactivity policy', async (t) => {
  let current = new Date('2026-12-21T18:00:00Z');
  const operations: unknown[] = [];
  const worker: Worker = { ...chat(), async setModel(action, id) { operations.push([action, id]); } };
  const hub = await fixture(t, { clock: () => current, workers: new Map([[rogster, worker]]) });
  const { http, leases } = hub;
  const modelPath = `/api/v1/nodes/${rogster}/model`;
  const policyPath = `/api/v1/nodes/${rogster}/policy`;
  await http('POST', modelPath, 404, { action: 'load', modelId: 'missing' });
  const first = await http('POST', modelPath, 200, { action: 'load', modelId: 'rogster-media-forge' });
  assert.equal(first.loadedModelId, 'rogster-media-forge');
  assert.equal(first.freeMemoryGB, 2);
  await http('POST', modelPath, 409, { action: 'load', modelId: 'flux-schnell-q4' });
  const swapped = await http('POST', modelPath, 200, { action: 'swap', modelId: 'flux-schnell-q4' });
  assert.equal(swapped.freeMemoryGB, 4);
  assert.equal(swapped.availableModels.find((item: any) => item.id === 'flux-schnell-q4').cachedOnDisk, true);
  assert.equal((await http('POST', modelPath, 200, { action: 'unload' })).loadedModelId, null);
  await http('PATCH', policyPath, 400, { autoUnloadIdleMinutes: -1 });
  await http('PATCH', policyPath, 200, { autoUnloadIdleMinutes: null });
  await http('POST', modelPath, 200, { action: 'load', modelId: 'flux-schnell-q4' });
  current = new Date(current.getTime() + 60_000);
  assert.deepEqual(await leases.autoUnloadIdleModels(), []);
  await http('PATCH', policyPath, 200, { autoUnloadIdleMinutes: 1 });
  const busy = await http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [rogster] });
  await http('POST', sessionPath(busy.id, 'resume'), 200, {});
  current = new Date(current.getTime() + 60_000);
  assert.deepEqual(await leases.autoUnloadIdleModels(), []);
  await http('POST', sessionPath(busy.id, 'pause'), 200, { mode: 'soft' });
  assert.deepEqual(await leases.autoUnloadIdleModels(), []);
  current = new Date(current.getTime() + 60_000);
  assert.equal((await leases.autoUnloadIdleModels())[0].freeMemoryGB, 12);
  assert.deepEqual(operations, [['load', 'rogster-media-forge'], ['swap', 'flux-schnell-q4'], ['unload', null],
    ['load', 'flux-schnell-q4'], ['unload', null]]);
});

test('memory CRUD validates scope, confidence, source, and style patches', async (t) => {
  const hub = await fixture(t, { workers: new Map([[studio, chat()]]) });
  const { http } = hub;
  const session = await http('POST', '/api/v1/sessions', 201, {});
  const turn = await http('POST', sessionPath(session.id, 'messages'), 202, { blocks: [{ kind: 'file', artifactId: 'art_file', mimeType: 'text/plain' }] });
  await end(hub, turn.jobId);
  const memory = await http('POST', '/api/v1/memories', 201, { scope: 'project', content: 'Store this', sourceMessageId: turn.message.id });
  const path = `/api/v1/memories/${memory.id}`;
  await http('POST', '/api/v1/memories', 404, { content: 'Bad source', sourceMessageId: 'missing' });
  assert.equal((await http('GET', path, 200)).sourceMessageId, turn.message.id);
  assert.equal((await http('GET', '/api/v1/memories?scope=project', 200)).length, 1);
  assert.equal((await http('GET', '/api/v1/memories?scope=global', 200)).length, 0);
  await http('PATCH', path, 400, { confidence: 2 });
  const revised = await http('PATCH', '/api/v1/memories', 200, { id: memory.id, pinned: true, sourceMessageId: null, scope: 'appDev' });
  assert.equal(revised.pinned, true);
  assert.equal(revised.scope, 'appDev');
  assert.equal(revised.sourceMessageId, null);
  await http('PATCH', path, 200, { confidence: 0.8 });
  await http('DELETE', `/api/v1/memories?id=${memory.id}`, 204);
  await http('GET', path, 404);
  const other = await http('POST', '/api/v1/memories', 201, { content: 'Other' });
  await http('DELETE', `/api/v1/memories/${other.id}`, 204);
  assert.deepEqual(await http('GET', '/api/v1/memories', 200), []);
  assert.equal((await http('GET', '/api/v1/style-profile', 200)).brevity, 'balanced');
  await http('PATCH', '/api/v1/style-profile', 400, { toneNotes: [4] });
  const profile = await http('PATCH', '/api/v1/style-profile', 200, { brevity: 'detailed', preferTables: true });
  assert.deepEqual(await http('GET', '/api/v1/style-profile', 200), profile);
});

test('pipeline passes draft and critique forward, while race returns sibling branches and aggregates both engines', async (t) => {
  const requests: WorkerRequest[] = [];
  const workers = new Map([[studio, chat('Studio', requests)], [m5, chat('M5', requests)], [cloud, chat('Codex', requests)], [deepseek, chat('DeepSeek', requests)]]);
  const hub = await fixture(t, { workers });
  const { http } = hub;
  const pipeline = await http('POST', '/api/v1/sessions', 201, { blueprintId: 'bp_app_sprint' });
  const turn = await http('POST', sessionPath(pipeline.id, 'messages'), 202, { prompt: 'Draft the app plan' });
  await end(hub, turn.jobId);
  assert.deepEqual(requests.map((item) => item.step.id), ['draft', 'critique', 'synthesize']);
  assert.deepEqual(requests.map((item) => item.previousSteps.map((step) => step.label)), [[], ['Draft'], ['Draft', 'Critique']]);
  assert.equal(requests[2].previousSteps[0].blocks[0].text, 'Studio draft');
  const chain = await http('GET', sessionPath(pipeline.id, 'messages'), 200);
  assert.deepEqual(chain.slice(1).map((message: any) => message.parentId), chain.slice(0, -1).map((message: any) => message.id));
  assert.equal(chain[2].provenance.nodeId, m5);
  const race = await http('POST', '/api/v1/sessions', 201, { mode: 'race', selectedEngineIds: [cloud, deepseek] });
  const comparison = await http('POST', sessionPath(race.id, 'messages'), 202, { prompt: 'Compare' });
  const completed = await end(hub, comparison.jobId);
  const siblings = await http('GET', sessionPath(race.id, 'messages'), 200);
  assert.deepEqual(siblings.slice(1).map((message: any) => message.parentId), [comparison.message.id, comparison.message.id]);
  assert.deepEqual(new Set(siblings.slice(1).map((message: any) => message.provenance.engineId)), new Set([cloud, deepseek]));
  assert.equal(objectPayload(completed).messageIds.length, 2);
  await http('PATCH', sessionPath(race.id), 200, { activeLeafMessageId: siblings[2].id });
  const ledger = await http('GET', sessionPath(race.id, 'ledger'), 200);
  assert.equal(ledger.inputTokens, 14);
  assert.equal(ledger.byParticipant[deepseek].estimatedCostUsd, 0.02);
  assert.equal(ledger.byParticipant[cloud].outputTokens, 3);
});

test('parallel Media Lab combines text with image, HLS video and audio, and skips a gaming ROGSTER', async (t) => {
  const calls: WorkerRequest[] = [];
  const media: Worker = {
    async *run(request) {
      calls.push(request);
      yield { kind: 'artifactProgress', seq: 1, block: { id: 'preview', artifactId: 'art_image', kind: 'image', progress: 0.5, previewUrl: 'https://worker.invalid/preview' } };
      yield { kind: 'artifactReady', seq: 2, block: { id: 'image', artifactId: 'art_image', kind: 'image', mimeType: 'image/png', sourceNodeUrl: 'https://worker.invalid/image' } };
      yield { kind: 'artifactReady', seq: 3, block: { id: 'video', kind: 'video', hlsUrl: 'https://worker.invalid/playlist.m3u8' } };
      yield { kind: 'artifactReady', seq: 4, block: { id: 'audio', kind: 'audio', localCachePath: 'artifacts/audio.wav' } };
      yield { kind: 'usage', seq: 5, usage: { ...usage, mediaRenderSeconds: 8 } };
    },
  };
  const hub = await fixture(t, { workers: new Map([[studio, chat('Studio', calls)], [rogster, media]]) });
  const { http } = hub;
  const session = await http('POST', '/api/v1/sessions', 201, { blueprintId: 'bp_media_lab' });
  const turn = await http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'Forge a clip' });
  const stream = await sse(hub, `?jobId=${turn.jobId}`);
  try {
    const preview = await stream.next((event) => event.kind === 'artifactProgress');
    assert.equal(objectPayload(preview).block.progress, 0.5);
    const done = await stream.next((event) => event.kind === 'jobCompleted');
    assert.equal(objectPayload(done).degraded, false);
  } finally { stream.close(); }
  const result = (await http('GET', sessionPath(session.id, 'messages'), 200)).at(-1);
  assert.deepEqual(result.blocks.map((item: any) => item.kind), ['text', 'image', 'video', 'audio']);
  assert.equal(result.blocks[1].progress, 1);
  assert.equal(result.blocks[1].sourceNodeId, rogster);
  assert.equal(result.blocks[1].previewUrl, 'https://worker.invalid/preview');
  assert.equal(result.blocks[2].hlsUrl, 'https://worker.invalid/playlist.m3u8');
  assert.equal(result.blocks[3].localCachePath, 'artifacts/audio.wav');
  const ledger = await http('GET', sessionPath(session.id, 'ledger'), 200);
  assert.equal(ledger.mediaRenderSeconds, 8);
  assert.equal(ledger.byParticipant[rogster].mediaRenderSeconds, 8);
  await http('PATCH', `/api/v1/nodes/${rogster}/telemetry`, 200, { gamingFlag: true });
  const degraded = await http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'Try again' });
  assert.equal(objectPayload(await end(hub, degraded.jobId)).degraded, true);
  assert.equal(calls.filter((call) => call.route.nodeId === rogster).length, 1);
});

test('live offline telemetry aborts one route and restarts its step on compatible compute', async (t) => {
  const stalled: Worker = { async *run(_request, signal) {
    yield { kind: 'token', seq: 1, text: 'partial' };
    await delay(30_000, undefined, { signal });
  } };
  const hub = await fixture(t, { workers: new Map([[studio, stalled], [m5, chat('Backup')]]) });
  const { http } = hub;
  const session = await http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio, m5] });
  const turn = await http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'Continue' });
  const stream = await sse(hub, `?jobId=${turn.jobId}`);
  try {
    const initial = await stream.next((event) => event.kind === 'token');
    assert.equal(objectPayload(initial).participantId, studio);
    await http('PATCH', `/api/v1/nodes/${studio}/telemetry`, 200, { online: false });
    await stream.next((event) => event.kind === 'jobError' && objectPayload(event).discardPartial === true);
    assert.equal(objectPayload(await stream.next((event) => event.kind === 'token')).participantId, m5);
    await stream.next((event) => event.kind === 'jobCompleted');
  } finally { stream.close(); }
  const result = (await http('GET', sessionPath(session.id, 'messages'), 200)).at(-1);
  assert.equal(result.blocks[0].text, 'Backup answer');
});

test('approval emits an ordered card, persists either decision, and forwards it exactly once on worker resume', async (t) => {
  const continuation: WorkerRequest[] = [];
  const worker: Worker = { async *run(request) {
    if (!request.resumeAfter) {
      yield { kind: 'thinking', seq: 1, text: 'Plan a tool call' };
      yield { kind: 'toolCall', seq: 2, toolCall: { id: `tc_${request.jobId}`, toolName: 'workspace.test', summary: 'Run tests', argumentsJson: '{"suite":"unit"}', diffPreview: '+ test' } };
      assert.fail('Worker should be disconnected at the approval boundary');
    }
    continuation.push(request);
    yield { kind: 'artifactReady', seq: 3, block: { id: 'diff', kind: 'codeDiff', text: '+ test' } };
    yield { kind: 'token', seq: 4, text: request.approvals[0].approvalState };
  } };
  const hub = await fixture(t, { workers: new Map([[studio, worker]]) });
  const { http } = hub;
  const session = await http('POST', '/api/v1/sessions', 201, {});
  await http('POST', '/api/v1/approvals/missing', 404, { decision: 'approved' });
  await http('POST', sessionPath(session.id, 'messages'), 400, { blocks: [{ kind: 'toolCall', toolCall: {} }] });
  for (const decision of ['approved', 'rejected'] as const) {
    const turn = await http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'Try a tool' });
    const stream = await sse(hub, `?jobId=${turn.jobId}`);
    try {
      assert.equal((await stream.next()).kind, 'thinking');
      const requested = await stream.next();
      assert.equal(requested.kind, 'toolApprovalRequested');
      const call = objectPayload(requested).toolCall;
      assert.equal(call.approvalState, 'pending');
      const path = `/api/v1/approvals/${call.id}`;
      const pending = (await http('GET', sessionPath(session.id, 'messages'), 200)).at(-1).blocks[1];
      assert.equal(pending.toolCall.approvalState, 'pending');
      if (decision === 'rejected') await http('POST', sessionPath(session.id, 'pause'), 200, { mode: 'soft' });
      const result = await http('POST', path, 200, { decision });
      assert.equal(result.approvalState, decision);
      assert.match(result.decidedAt, /Z$/);
      assert.deepEqual(await http('POST', path, 200, { decision }), result);
      await http('POST', path, 409, { decision: decision === 'approved' ? 'rejected' : 'approved' });
      if (decision === 'rejected') await http('POST', sessionPath(session.id, 'resume'), 200);
      assert.deepEqual(objectPayload(await stream.next((event) => event.kind === 'toolApprovalResolved')).toolCall, result);
      await stream.next((event) => event.kind === 'jobCompleted');
      const message = (await http('GET', sessionPath(session.id, 'messages'), 200)).at(-1);
      assert.equal(message.blocks[1].toolCall.approvalState, decision);
      assert.equal(message.blocks[2].kind, 'codeDiff');
      assert.equal(message.blocks[3].text, decision);
    } finally { stream.close(); }
  }
  assert.equal(continuation.length, 2);
  assert(continuation.every((request) => request.resumeAfter === 2));
});

test('WebSocket peers synchronize REST and bidirectional controller/stage session changes', async (t) => {
  const hub = await fixture(t);
  const session = await hub.http('POST', '/api/v1/sessions', 201, {});
  const duo = await websocket(hub, t, session.id);
  const ipad = await websocket(hub, t);
  assert.equal((await duo.next((message) => message.type === 'state')).state.sessions[0].id, session.id);
  await ipad.next((message) => message.type === 'state');
  ipad.send({ type: 'subscribe', sessionId: session.id });
  await ipad.next((message) => message.type === 'state');
  duo.send({ type: 'companionRole', deviceId: 'iphone-duo', role: 'controller' });
  const event = (await ipad.next((message) => message.type === 'event')).event;
  assert.equal(event.payload.session.companionRoles['iphone-duo'], 'controller');
  assert.equal((await duo.next((message) => message.type === 'ack')).session.id, session.id);
  ipad.send({ type: 'sessionUpdate', patch: { title: 'Shared Session' } });
  const update = await duo.next((message) => message.event?.payload.session.title === 'Shared Session');
  assert.equal(update.event.kind, 'sessionUpdated');
  await hub.http('POST', sessionPath(session.id, 'companion-role'), 200, { deviceId: 'ipad-pro-13', role: 'stage' });
  const stage = await duo.next((message) => message.event?.payload.session.companionRoles['ipad-pro-13'] === 'stage');
  assert.deepEqual(stage.event.payload.session.companionRoles, { 'iphone-duo': 'controller', 'ipad-pro-13': 'stage' });
  ipad.send({ type: 'companionRole', deviceId: 'ipad-pro-13', role: 'mirror' });
  assert.equal((await duo.next((message) => message.event?.payload.session.companionRoles['ipad-pro-13'] === 'mirror')).event.sessionId, session.id);
  ipad.send({ type: 'ping' });
  await ipad.next((message) => message.type === 'pong');
  ipad.send({ type: 'companionRole', deviceId: 'ipad-pro-13', role: 'invalid' });
  assert.equal((await ipad.next((message) => message.type === 'error')).status, 400);
});

test('file-backed SQLite recovers an interrupted turn and replays its saved stream', async (t) => {
  const directory = await mkdtemp(join(tmpdir(), 'alena-hub-'));
  const path = join(directory, 'hub.sqlite');
  t.after(() => rm(directory, { recursive: true, force: true }));
  const worker: Worker = { async *run(request, signal) {
    if (!request.resumeAfter) {
      yield { kind: 'token', seq: 1, text: 'before restart ' };
      await delay(30_000, undefined, { signal });
    }
    yield { kind: 'token', seq: request.resumeAfter + 1, text: 'after restart' };
  } };
  const workers = new Map([[studio, worker]]);
  const first = await fixture(t, { databasePath: path, workers });
  const session = await first.http('POST', '/api/v1/sessions', 201, { selectedNodeIds: [studio] });
  const turn = await first.http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'Persist me' });
  const stream = await sse(first, `?jobId=${turn.jobId}`);
  const token = await stream.next();
  stream.close();
  await first.close();
  const disk = new HubRepository(path);
  try {
    // Recreate the persisted state left by a process that exited before graceful shutdown.
    const job = disk.job(turn.jobId);
    disk.saveJob({ ...job, status: 'running' });
    disk.saveSession({ ...disk.session(session.id), status: 'active' });
    disk.saveNode({ ...disk.node(studio), activeLeaseSessionId: session.id });
  } finally { disk.close(); }
  const next = await fixture(t, { databasePath: path, workers });
  assert.equal((await next.http('GET', sessionPath(session.id), 200)).status, 'paused');
  assert.equal(next.leases.snapshot().nodes[studio], null);
  const resumed = await sse(next, `?jobId=${turn.jobId}`, `${token.jobId}:${token.seq}`);
  try {
    assert.equal((await resumed.next()).kind, 'jobPaused');
    await next.http('POST', sessionPath(session.id, 'resume'), 200);
    assert.equal(objectPayload(await resumed.next((event) => event.kind === 'token')).text, 'after restart');
    await resumed.next((event) => event.kind === 'jobCompleted');
  } finally { resumed.close(); }
  assert.equal((await next.http('GET', sessionPath(session.id, 'messages'), 200)).at(-1).blocks[0].text, 'before restart after restart');
  await next.close();
});

test('HTTP worker transport streams split UTF-8 NDJSON and sends model control with worker auth', async (t) => {
  const seen: any[] = [];
  const workerServer = createServer(async (request, response) => {
    const buffers = [];
    for await (const chunk of request) buffers.push(chunk);
    seen.push({ path: request.url, body: JSON.parse(Buffer.concat(buffers).toString()), authorization: request.headers.authorization });
    if (request.url === '/local/model') { response.writeHead(204).end(); return; }
    response.writeHead(200, { 'Content-Type': 'application/x-ndjson' });
    const bytes = Buffer.from('{"seq":1,"kind":"token","text":"Ready 🌱"}\n{"seq":2,"kind":"usage","usage":{"inputTokens":2}}\n');
    const split = bytes.indexOf(Buffer.from('🌱')) + 1;
    response.write(bytes.subarray(0, split));
    setImmediate(() => response.end(bytes.subarray(split)));
  });
  workerServer.listen(0, '127.0.0.1');
  await once(workerServer, 'listening');
  t.after(() => new Promise<void>((resolve) => workerServer.close(() => resolve())));
  const address = workerServer.address();
  assert(address && typeof address !== 'string');
  const worker = new HttpWorker(`http://127.0.0.1:${address.port}/local`, 'local-auth');
  const hub = await fixture(t, { workers: new Map([[studio, worker]]) });
  const session = await hub.http('POST', '/api/v1/sessions', 201, { localOnly: true });
  const turn = await hub.http('POST', sessionPath(session.id, 'messages'), 202, { prompt: 'a seed' });
  await end(hub, turn.jobId);
  const output = (await hub.http('GET', sessionPath(session.id, 'messages'), 200)).at(-1);
  assert.equal(output.blocks[0].text, 'Ready 🌱');
  assert.deepEqual(seen.map((call) => [call.path, call.authorization]), [['/local/model', 'Bearer local-auth'], ['/local/turn', 'Bearer local-auth']]);
  assert.deepEqual(seen[0].body, { action: 'load', modelId: 'qwen3-32b-q4' });
  assert.equal(seen[1].body.localOnly, true);
  assert.equal(seen[1].body.history[0].blocks[0].text, 'a seed');
});
