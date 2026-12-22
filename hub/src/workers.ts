import { StringDecoder } from 'node:string_decoder';
import type { Block, MediaForgeProgress, MediaForgeRequest, Message, PresetStep, Route, ToolCall, Usage } from './types.ts';

type WorkerOutput =
  | { kind: 'token' | 'thinking'; text: string }
  | { kind: 'artifactProgress'; block: Block; progress?: MediaForgeProgress }
  | { kind: 'artifactReady'; block: Block }
  | { kind: 'toolCall'; toolCall: Pick<ToolCall, 'id' | 'toolName' | 'summary' | 'argumentsJson' | 'diffPreview'> };
export type WorkerFrame = { seq: number } & (WorkerOutput | { kind: 'usage'; usage: Usage });

export interface WorkerRequest {
  jobId: string;
  sessionId: string;
  messageId: string;
  step: PresetStep;
  attempt: number;
  resumeAfter: number;
  route: Route;
  localOnly: boolean;
  history: Message[];
  previousSteps: { label: string; blocks: Block[] }[];
  memories: { id: string; content: string }[];
  styleInstruction: string;
  approvals: ToolCall[];
  checkpoint?: Block[];
  mediaForge?: MediaForgeRequest;
  artifactReady?: boolean;
  vramLimitGB?: number;
}

export interface Worker {
  run(request: WorkerRequest, signal: AbortSignal): AsyncIterable<WorkerFrame>;
  setModel?(action: 'load' | 'swap' | 'unload', modelId: string | null): Promise<void>;
}

export class HttpWorker implements Worker {
  private readonly base: URL;
  private readonly token?: string;

  constructor(url: string, token?: string) {
    this.base = new URL(url.endsWith('/') ? url : `${url}/`);
    if (!['http:', 'https:'].includes(this.base.protocol) || this.base.username || this.base.password || this.base.search || this.base.hash) {
      throw new Error('Worker URL must be an HTTP(S) base URL');
    }
    this.token = token;
  }

  private async send(path: string, payload: unknown, signal: AbortSignal): Promise<Response> {
    const headers = new Headers({ 'Content-Type': 'application/json' });
    if (this.token) headers.set('Authorization', `Bearer ${this.token}`);
    const response = await fetch(new URL(path, this.base), {
      method: 'POST', headers, body: JSON.stringify(payload), signal, redirect: 'error',
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new Error(`Worker returned HTTP ${response.status}`);
    }
    return response;
  }

  async *run(request: WorkerRequest, signal: AbortSignal): AsyncIterable<WorkerFrame> {
    const response = await this.send('turn', request, signal);
    if (!response.body) throw new Error('Worker response is missing a stream');
    const decoder = new StringDecoder('utf8');
    let pending = '';
    for await (const bytes of response.body) {
      pending += decoder.write(Buffer.from(bytes));
      let newline = pending.indexOf('\n');
      while (newline !== -1) {
        const line = pending.slice(0, newline);
        pending = pending.slice(newline + 1);
        if (line.length > 1_048_576) throw new Error('Worker frame exceeds size limit');
        if (line.trim()) yield JSON.parse(line) as WorkerFrame;
        newline = pending.indexOf('\n');
      }
      if (pending.length > 1_048_576) throw new Error('Worker frame exceeds size limit');
    }
    pending += decoder.end();
    if (pending.trim()) yield JSON.parse(pending) as WorkerFrame;
  }

  async setModel(action: 'load' | 'swap' | 'unload', modelId: string | null): Promise<void> {
    const response = await this.send('model', { action, modelId }, AbortSignal.timeout(120_000));
    await response.body?.cancel();
  }
}
