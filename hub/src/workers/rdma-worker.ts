import { utcTimestamp } from '../db.ts';
import { rdmaNodes } from '../leases.ts';
import type { ComputeNode, RDMAClusterTelemetry } from '../types.ts';
import type { Worker, WorkerFrame, WorkerRequest } from '../workers.ts';

const defaultEndpoint = 'http://10.77.77.1:8088/v1/chat/completions';
const maxEventSize = 1_048_576;
type ModelControl = NonNullable<Worker['setModel']>;
type LinkState = RDMAClusterTelemetry['tb5LinkState'];
type Measurements = Partial<Pick<RDMAClusterTelemetry,
  'tb5LinkState' | 'tb5BandwidthGbps' | 'studioMemoryUsedGB' | 'm5ProMemoryUsedGB' | 'tokensPerSec'>>;

export interface RDMAWorkerOptions {
  endpoint?: string;
  modelEndpoint?: string;
  fetch?: typeof fetch;
  controlModel?: ModelControl;
  clock?: () => Date;
  onTelemetry?: (request: WorkerRequest) => void;
}

function httpUrl(value: string): URL {
  const url = new URL(value);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) throw new Error('Expected an HTTP(S) RDMA URL');
  return url;
}

async function* serverEvents(body: ReadableStream<Uint8Array>): AsyncIterable<string> {
  const decoder = new TextDecoder();
  let pending = '';
  let data = '';
  for await (const bytes of body) {
    pending += decoder.decode(bytes, { stream: true });
    let newline = pending.indexOf('\n');
    while (newline !== -1) {
      const line = pending.slice(0, newline).replace(/\r$/, '');
      pending = pending.slice(newline + 1);
      if (line.startsWith('data:')) data += line.slice(5).replace(/^ /, '') + '\n';
      if (data.length > maxEventSize || line.length > maxEventSize) throw new Error('RDMA event exceeds size limit');
      if (!line && data) {
        yield data.trimEnd();
        data = '';
      }
      newline = pending.indexOf('\n');
    }
    if (pending.length > maxEventSize) throw new Error('RDMA event exceeds size limit');
  }
  if (data || pending.trim()) throw new Error('Incomplete RDMA event');
}

function messages(request: WorkerRequest) {
  const context = [
    request.styleInstruction,
    ...request.memories.map((memory) => memory.content),
    ...request.previousSteps.map((step) => `${step.label}: ${step.blocks.map((block) => block.text ?? '').join('')}`),
  ].filter(Boolean).join('\n');
  const result = request.history.flatMap((message) => {
    const content = message.blocks.filter((block) => block.kind === 'text' || block.kind === 'codeDiff')
      .map((block) => block.text ?? '').join('\n');
    return content ? [{ role: message.role === 'tool' ? 'system' : message.role, content }] : [];
  });
  if (context) result.unshift({ role: 'system', content: context });
  if (request.checkpoint?.length) {
    const content = request.checkpoint.map((block) => block.kind === 'thinking' ? `<think>${block.text ?? ''}</think>` : block.text ?? '').join('');
    result.push({ role: 'assistant', content },
      { role: 'user', content: 'Continue from this checkpoint. Do not repeat the previous response.' });
  }
  return result;
}

function measure(value: unknown, max = Number.MAX_SAFE_INTEGER): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= max ? value : undefined;
}

export class RDMAReasoningWorker implements Worker {
  private readonly endpoint: URL;
  private readonly modelEndpoint: URL;
  private readonly fetch: typeof fetch;
  private readonly options: RDMAWorkerOptions;
  private readonly explicitModelControl: boolean;
  private measurements: Measurements = {};
  private reachable = true;

  constructor(options: RDMAWorkerOptions = {}) {
    this.options = options;
    this.endpoint = httpUrl(options.endpoint ?? process.env.ALENA_RDMA_ENDPOINT ?? defaultEndpoint);
    const configuredControl = options.modelEndpoint ?? process.env.ALENA_RDMA_MODEL_ENDPOINT;
    this.modelEndpoint = configuredControl ? httpUrl(configuredControl) : new URL('model', this.endpoint);
    this.explicitModelControl = Boolean(configuredControl);
    this.fetch = options.fetch ?? fetch;
  }

  telemetry(cluster: ComputeNode, studio: ComputeNode, m5Pro: ComputeNode, activityAt: string): RDMAClusterTelemetry {
    const now = this.options.clock?.() ?? new Date();
    const links = [studio, m5Pro].filter((peer) => peer.online && peer.rdmaLinkActive).length;
    const tb5LinkState: LinkState = !cluster.online || !cluster.rdmaLinkActive || !links || !this.reachable ? 'disconnected'
      : links < 2 ? 'degraded' : this.measurements.tb5LinkState ?? 'connected';
    const clusterUsed = cluster.totalMemoryGB - cluster.freeMemoryGB;
    const studioMemoryUsedGB = cluster.loadedModelId ? this.measurements.studioMemoryUsedGB ?? clusterUsed * 0.36
      : studio.totalMemoryGB - studio.freeMemoryGB;
    const m5ProMemoryUsedGB = cluster.loadedModelId ? this.measurements.m5ProMemoryUsedGB ?? clusterUsed * 0.64
      : m5Pro.totalMemoryGB - m5Pro.freeMemoryGB;
    const combinedUsedMemoryGB = studioMemoryUsedGB + m5ProMemoryUsedGB;
    return {
      clusterNodeId: 'node_rdma', subnet: cluster.rdmaSubnet ?? '10.77.77.x', tb5LinkState,
      tb5BandwidthGbps: tb5LinkState === 'disconnected' ? 0 : this.measurements.tb5BandwidthGbps ?? (tb5LinkState === 'connected' ? 80 : 0),
      combinedTotalMemoryGB: 100, combinedUsedMemoryGB, combinedFreeMemoryGB: 100 - combinedUsedMemoryGB,
      studioMemoryUsedGB, studioMemoryTotalGB: 36, m5ProMemoryUsedGB, m5ProMemoryTotalGB: 64,
      loadedModelId: cluster.loadedModelId, tokensPerSec: cluster.activeLeaseSessionId ? this.measurements.tokensPerSec ?? 0 : 0,
      autoUnloadRemainingSeconds: !cluster.loadedModelId || cluster.activeLeaseSessionId || cluster.autoUnloadIdleMinutes === null ? null
        : Math.max(0, Math.ceil((Date.parse(activityAt) + cluster.autoUnloadIdleMinutes * 60_000 - now.getTime()) / 1000)),
      exclusiveLeaseSessionId: cluster.activeLeaseSessionId,
      lockedPeerNodeIds: cluster.activeLeaseSessionId ? rdmaNodes.filter((id) =>
        (id === studio.id ? studio : m5Pro).activeLeaseSessionId === cluster.activeLeaseSessionId) : [],
      updatedAt: utcTimestamp(now),
    };
  }

  async setModel(action: 'load' | 'swap' | 'unload', modelId: string | null): Promise<void> {
    if (this.options.controlModel) await this.options.controlModel(action, modelId);
    else if (action === 'unload' || this.explicitModelControl) {
      const response = await this.fetch(this.modelEndpoint, {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ action, modelId }),
        signal: AbortSignal.timeout(30_000), redirect: 'error',
      });
      await response.body?.cancel();
      if (!response.ok) throw new Error(`RDMA model control returned HTTP ${response.status}`);
    }
    this.measurements = {};
  }

  async *run(request: WorkerRequest, signal: AbortSignal): AsyncIterable<WorkerFrame> {
    const started = performance.now();
    let seq = request.resumeAfter;
    let chunks = 0;
    let inputTokens = 0;
    let outputTokens: number | undefined;
    let finished = false;
    let receivedResponse = false;
    this.measurements.tokensPerSec = 0;
    try {
      const response = await this.fetch(this.endpoint, {
        method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
        body: JSON.stringify({ model: request.route.modelId, messages: messages(request), stream: true }),
        signal, redirect: 'error',
      });
      receivedResponse = true;
      this.reachable = true;
      if (!response.ok || !response.body) {
        await response.body?.cancel();
        throw new Error(`RDMA worker returned HTTP ${response.status} without a completion stream`);
      }
      for await (const data of serverEvents(response.body)) {
        signal.throwIfAborted();
        if (data === '[DONE]') { finished = true; break; }
        const frame = JSON.parse(data);
        if (frame.error) throw new Error('RDMA completion failed');
        const choice = frame.choices?.[0];
        const delta = choice?.delta;
        const reasoning = delta?.reasoning_content ?? delta?.reasoning;
        if (typeof reasoning === 'string' && reasoning) {
          chunks += 1;
          yield { seq: ++seq, kind: 'thinking', text: reasoning };
        }
        if (typeof delta?.content === 'string' && delta.content) {
          chunks += 1;
          yield { seq: ++seq, kind: 'token', text: delta.content };
        }
        finished ||= Boolean(choice?.finish_reason);
        inputTokens = Math.floor(measure(frame.usage?.prompt_tokens) ?? inputTokens);
        outputTokens = measure(frame.usage?.completion_tokens) ?? outputTokens;
        const telemetry = frame.rdmaTelemetry;
        if (['connected', 'degraded', 'disconnected'].includes(telemetry?.tb5LinkState)) {
          this.measurements.tb5LinkState = telemetry.tb5LinkState;
        }
        for (const [key, max] of [['tb5BandwidthGbps', 120], ['studioMemoryUsedGB', 36], ['m5ProMemoryUsedGB', 64]] as const) {
          this.measurements[key] = measure(telemetry?.[key], max) ?? this.measurements[key];
        }
        this.measurements.tokensPerSec = measure(telemetry?.tokensPerSec) ?? (outputTokens ?? chunks) /
          Math.max((performance.now() - started) / 1000, 0.001);
        this.options.onTelemetry?.(request);
      }
      signal.throwIfAborted();
      if (!finished) throw new Error('RDMA completion stream ended before its finish marker');
      yield { seq: ++seq, kind: 'usage', usage: {
        inputTokens, outputTokens: Math.floor(outputTokens ?? chunks), tokensPerSec: this.measurements.tokensPerSec ?? 0,
        mediaRenderSeconds: 0, estimatedCostUsd: 0,
      } };
    } catch (error) {
      if (!signal.aborted) {
        this.reachable = receivedResponse;
        this.options.onTelemetry?.(request);
      }
      throw error;
    }
  }
}
