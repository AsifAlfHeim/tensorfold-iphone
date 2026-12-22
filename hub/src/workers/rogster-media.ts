import { EventEmitter, once } from 'node:events';
import { existsSync } from 'node:fs';
import { utcTimestamp } from '../db.ts';
import type { GamingFlagStatus, MediaForgeProgress } from '../types.ts';
import { identifier, integer, number, string } from '../validate.ts';
import type { Worker, WorkerFrame, WorkerRequest } from '../workers.ts';

const gamingBanner = 'Media Forge is paused while ROGSTER is gaming.';
const vramTotalGB = 12;
class VramBudgetError extends Error {}

export interface RogsterMediaOptions {
  backend?: Worker;
  flagPath?: string;
  gamingState?: () => boolean;
  clock?: () => Date;
  onStatus?: (status: GamingFlagStatus) => void;
  onPause?: (request: WorkerRequest, status: GamingFlagStatus, progress?: MediaForgeProgress) => void;
  onProgress?: (request: WorkerRequest, progress: MediaForgeProgress) => void;
  onSuspendModel?: (request: WorkerRequest) => Promise<void>;
  onResumeModel?: (request: WorkerRequest) => Promise<void>;
}

interface Render {
  request: WorkerRequest;
  controller: AbortController;
  paused: boolean;
  ready: boolean;
  progress?: MediaForgeProgress;
}

export class RogsterMediaForgeWorker implements Worker {
  private readonly options: RogsterMediaOptions;
  private readonly flagPath: string;
  private readonly changes = new EventEmitter();
  private readonly renders = new Map<string, Render>();
  private manual = false;
  private active = false;
  private source: GamingFlagStatus['source'];
  private updatedAt: string;

  constructor(options: RogsterMediaOptions = {}) {
    this.options = options;
    this.flagPath = options.flagPath ?? process.env.ALENA_ROGSTER_GAMING_FLAG ?? 'GAMING.flag';
    this.source = options.gamingState ? 'process' : 'flagFile';
    this.updatedAt = this.now();
  }

  private now(): string { return utcTimestamp(this.options.clock?.() ?? new Date()); }

  status(): GamingFlagStatus {
    return {
      active: this.active, source: this.source, pausedJobIds: [...this.renders.values()]
        .filter((render) => render.paused).map((render) => render.request.jobId),
      bannerText: this.active ? gamingBanner : null, updatedAt: this.updatedAt,
    };
  }

  private publish(): void {
    this.updatedAt = this.now();
    this.options.onStatus?.(this.status());
  }

  refreshGamingFlag(): GamingFlagStatus {
    const detected = this.options.gamingState?.() ?? existsSync(this.flagPath);
    const source = detected || !this.manual ? (this.options.gamingState ? 'process' : 'flagFile') : 'manual';
    return this.updateFlag(detected || this.manual, source);
  }

  setGamingFlag(active: boolean): GamingFlagStatus {
    this.manual = active;
    const detected = this.options.gamingState?.() ?? existsSync(this.flagPath);
    if (detected) return this.refreshGamingFlag();
    return this.updateFlag(active, 'manual');
  }

  private updateFlag(active: boolean, source: GamingFlagStatus['source']): GamingFlagStatus {
    if (!this.manual && !active && this.source === 'manual') source = 'manual';
    if (this.active !== active || this.source !== source) {
      this.active = active;
      this.source = source;
      if (active) {
        const paused = [...this.renders.values()].filter((render) => !render.ready && !render.paused);
        for (const render of paused) this.stopForGaming(render);
        this.publish();
        for (const render of paused) this.reportPause(render);
      } else this.publish();
      this.changes.emit('flag');
    }
    return this.status();
  }

  private stopForGaming(render: Render): void {
    render.paused = true;
    render.controller.abort(new Error('ROGSTER gaming pause'));
  }

  private reportPause(render: Render): void {
    this.options.onPause?.(render.request, this.status(), render.progress && {
      ...render.progress, pausedForGaming: true,
    });
  }

  async waitForGaming(signal: AbortSignal): Promise<void> {
    while (this.refreshGamingFlag().active) {
      signal.throwIfAborted();
      await once(this.changes, 'flag', { signal });
    }
    signal.throwIfAborted();
  }

  async setModel(action: 'load' | 'swap' | 'unload', modelId: string | null): Promise<void> {
    if (!this.options.backend) throw new Error('ROGSTER Media Forge backend is not configured');
    await this.options.backend.setModel?.(action, modelId);
  }

  private progress(request: WorkerRequest, frame: Extract<WorkerFrame, { kind: 'artifactProgress' }>): MediaForgeProgress | undefined {
    if (!frame.progress && !request.mediaForge) return undefined;
    const progress = frame.progress;
    if (!progress || (request.mediaForge && frame.block.kind !== request.mediaForge.kind) || !['image', 'video', 'audio'].includes(frame.block.kind)) {
      throw new Error('Expected Media Forge progress for the requested kind');
    }
    const totalSteps = integer(progress.totalSteps, 'totalSteps', 1, Number.MAX_SAFE_INTEGER);
    const step = integer(progress.step, 'step', 0, totalSteps);
    if (progress.vramUsedGB > vramTotalGB) throw new VramBudgetError('ROGSTER exceeded its VRAM budget');
    return {
      jobId: request.jobId, artifactId: identifier(frame.block.artifactId ?? frame.block.id, 'artifactId'),
      kind: frame.block.kind as MediaForgeProgress['kind'], step, totalSteps, progress: step / totalSteps,
      etaSeconds: number(progress.etaSeconds, 'etaSeconds', 0, Number.MAX_SAFE_INTEGER),
      vramUsedGB: number(progress.vramUsedGB, 'vramUsedGB', 0, vramTotalGB), vramTotalGB,
      previewUrl: progress.previewUrl == null ? frame.block.previewUrl ?? null : string(progress.previewUrl, 'previewUrl', 4096),
      previewDataBase64: progress.previewDataBase64 == null ? null : string(progress.previewDataBase64, 'previewDataBase64', 1_000_000),
      pausedForGaming: false,
    };
  }

  async *run(request: WorkerRequest, signal: AbortSignal): AsyncIterable<WorkerFrame> {
    const backend = this.options.backend;
    if (!backend) throw new Error('ROGSTER Media Forge backend is not configured');
    const checkpoint = request.checkpoint?.find((block) => block.kind === request.mediaForge?.kind);
    const render: Render = { request, controller: new AbortController(), paused: false, ready: request.artifactReady ?? false };
    this.renders.set(request.jobId, render);
    let cursor = request.resumeAfter;
    let artifactId = checkpoint?.artifactId ?? checkpoint?.id;
    try {
      if (this.active && !render.ready) {
        this.stopForGaming(render);
        this.publish();
        this.reportPause(render);
      }
      for (;;) {
        signal.throwIfAborted();
        if (render.paused) {
          await this.options.onSuspendModel?.(request);
          await this.waitForGaming(signal);
          try { await this.options.onResumeModel?.(request); }
          catch (error) { if (this.active) continue; throw error; }
          if (this.active) continue;
          render.controller = new AbortController();
          render.paused = false;
          this.publish();
        }
        const attemptSignal = AbortSignal.any([signal, render.controller.signal, AbortSignal.timeout(30 * 60_000)]);
        try {
          for await (const frame of backend.run({ ...request, resumeAfter: cursor, vramLimitGB: vramTotalGB }, attemptSignal)) {
            this.refreshGamingFlag();
            attemptSignal.throwIfAborted();
            if (frame.seq <= cursor) continue;
            let output = frame;
            if (frame.kind === 'artifactProgress') {
              const progress = this.progress(request, frame);
              if (progress) {
                if (request.mediaForge && artifactId && progress.artifactId !== artifactId) throw new Error('Media Forge artifact ID changed');
                if (request.mediaForge && render.progress &&
                  (progress.step < render.progress.step || progress.totalSteps !== render.progress.totalSteps)) {
                  throw new Error('Media Forge progress moved backward');
                }
                artifactId = progress.artifactId;
                render.progress = progress;
                output = { ...frame, progress, block: { ...frame.block, artifactId, progress: progress.progress, previewUrl: progress.previewUrl } };
                this.options.onProgress?.(request, progress);
              }
            } else if (frame.kind === 'artifactReady' && request.mediaForge) {
              const id = frame.block.artifactId ?? frame.block.id;
              if ((artifactId && id !== artifactId) || frame.block.kind !== request.mediaForge.kind ||
                !frame.block.mimeType || !frame.block.sourceNodeUrl) throw new Error('Invalid final Media Forge artifact');
              output = { ...frame, block: { ...frame.block, artifactId: id,
                previewUrl: frame.block.previewUrl ?? render.progress?.previewUrl ?? checkpoint?.previewUrl ?? null } };
              render.ready = true;
            }
            cursor = output.seq;
            yield output;
          }
          attemptSignal.throwIfAborted();
          if (request.mediaForge && !render.ready) throw new Error('ROGSTER stream ended before artifactReady');
          return;
        } catch (error) {
          if (error instanceof VramBudgetError && !signal.aborted) await this.options.onSuspendModel?.(request);
          if (signal.aborted || !render.paused) throw error;
        }
      }
    } finally {
      this.renders.delete(request.jobId);
      if (render.paused) this.publish();
    }
  }
}
