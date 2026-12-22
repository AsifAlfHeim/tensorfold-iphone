import { makeId } from './db.ts';
import type { HubRepository } from './db.ts';
import type { EventBus } from './events.ts';
import { rdmaNodes } from './leases.ts';
import type { LeaseManager } from './leases.ts';
import { HubError } from './types.ts';
import type { Block, Job, MediaForgeRequest, Message, Preset, PresetStep, Route, Scope, Session, StyleProfile, Suggestion, ToolCall, TurnStep, Usage } from './types.ts';
import { block, identifier, integer, number, object, oneOf, string } from './validate.ts';
import type { Worker, WorkerFrame, WorkerRequest } from './workers.ts';
import { RogsterMediaForgeWorker } from './workers/rogster-media.ts';

const zeroUsage: Usage = { inputTokens: 0, outputTokens: 0, tokensPerSec: 0, mediaRenderSeconds: 0, estimatedCostUsd: 0 };

export function styleInstruction(style: StyleProfile): string {
  return [
    `Use a ${style.brevity} level of detail. Directness preference: ${style.directness} on a 0 to 1 scale.`,
    style.preferTables ? 'Use tables for comparisons when appropriate.' : '',
    style.preferCodeFirst ? 'Lead with code when it answers the request.' : '',
    ...style.toneNotes,
  ].filter(Boolean).join('\n');
}

interface TurnInput {
  blocks?: Block[];
  parentId?: string | null;
  presetId?: string;
  memoryScope?: Scope;
  hardSwap?: boolean;
  fork?: boolean;
  mediaForge?: MediaForgeRequest;
}
interface Execution {
  controller: AbortController;
  participants: Map<string, { participantId: string; controller: AbortController }>;
  checkpoint?: () => Promise<void>;
}

export class Orchestrator {
  readonly repository: HubRepository;
  private readonly events: EventBus;
  private readonly leases: LeaseManager;
  private readonly workers: ReadonlyMap<string, Worker>;
  private readonly active = new Map<string, Execution>();
  private readonly tasks = new Set<Promise<void>>();
  private readonly participantWork = new Map<string, Promise<void>>();
  private readonly waiters = new Map<string, () => void>();
  private readonly unsubscribe: () => void;
  private closed = false;
  private swappingRDMA = false;

  constructor(repository: HubRepository, events: EventBus, leases: LeaseManager, workers: ReadonlyMap<string, Worker>) {
    this.repository = repository;
    this.events = events;
    this.leases = leases;
    this.workers = workers;
    this.unsubscribe = leases.onInterrupt((sessionId, participantId) => {
      const execution = this.active.get(sessionId);
      if (!execution) return;
      if (participantId) {
        for (const participant of execution.participants.values()) {
          if (participant.participantId === participantId) participant.controller.abort(new Error('Participant unavailable'));
        }
      } else {
        this.active.delete(sessionId);
        execution.controller.abort();
      }
    });
    for (const job of repository.interruptedJobs()) {
      this.leases.pause(job.sessionId, 'soft');
    }
  }

  private preset(session: Session, presetId?: string): Preset {
    const preset = this.repository.preset(presetId ?? session.presetId);
    if ((session.localOnly || preset.requiresLocalOnlySafe) && session.selectedEngineIds.length) {
      throw new HubError(403, 'This session or preset requires local compute');
    }
    if (!presetId && session.mode === 'race' && preset.executionKind !== 'race') {
      const race = this.repository.preset('preset_race');
      return { ...race, requiresLocalOnlySafe: preset.requiresLocalOnlySafe };
    }
    return preset;
  }

  start(sessionId: string, input: TurnInput) {
    if (this.closed) throw new HubError(503, 'Hub is shutting down');
    const result = this.repository.transaction(() => {
      const session = this.repository.session(sessionId);
      if (session.status === 'paused' || session.status === 'archived') throw new HubError(409, `Session is ${session.status}`);
      if (this.repository.openJob(sessionId)) throw new HubError(409, 'This session already has an unfinished turn');
      const media = input.mediaForge;
      const preset = this.preset(session, media ? 'preset_media_forge' : input.presetId);
      const parentId = input.parentId !== undefined ? input.parentId : session.activeLeafMessageId;
      if (parentId) this.repository.message(parentId, sessionId);
      const now = this.repository.now();
      let message: Message | null = null;
      if (input.fork) {
        if (!parentId) throw new HubError(400, 'fromMessageId is required');
        const history = this.repository.ancestry(sessionId, parentId);
        if (!history.some((item) => item.role === 'user')) throw new HubError(409, 'The branch has no user prompt to rerun');
      } else {
        if (!input.blocks?.length) throw new HubError(400, 'A prompt or blocks are required');
        message = this.repository.saveMessage({
          id: makeId('msg'), sessionId, parentId, branchLabel: null, role: 'user',
          blocks: input.blocks, provenance: null, createdAt: now,
        });
      }
      const memoryScope = input.memoryScope ?? (session.blueprintId ? this.repository.blueprint(session.blueprintId).memoryScope : 'global');
      const memories = this.repository.memories()
        .filter((fact) => (fact.scope === 'global' || fact.scope === memoryScope) && (fact.pinned || fact.confidence >= 0.5))
        .filter((fact) => !fact.sourceMessageId || session.localOnly || preset.requiresLocalOnlySafe ||
          !this.repository.session(this.repository.message(fact.sourceMessageId).sessionId).localOnly)
        .sort((left, right) => Number(right.pinned) - Number(left.pinned) || right.confidence - left.confidence)
        .slice(0, 16);
      const resultMessageId = makeId('msg');
      const raceStep = preset.steps[0];
      let definitions = preset.steps;
      if (media) {
        const node = this.repository.node('node_rogster');
        if (!this.workers.has(node.id)) throw new HubError(503, 'ROGSTER Media Forge is not configured');
        if (!node.online || node.gamingFlag || (node.activeLeaseSessionId && node.activeLeaseSessionId !== sessionId)) {
          throw new HubError(409, 'ROGSTER Media Forge is unavailable');
        }
        if (media.modelId && !node.availableModels.some((model) => model.id === media.modelId && model.capabilities.includes(media.kind))) {
          throw new HubError(400, 'The requested model does not support this media kind');
        }
        definitions = [{ id: 'media', label: 'Media Forge', capability: media.kind, preferredNodeIds: [node.id], mediaOnly: true }];
      } else if (preset.executionKind === 'race') {
        const ids = [...session.selectedNodeIds, ...session.selectedEngineIds];
        const configured = raceStep.preferredNodeIds.filter((id) => {
          if (!this.workers.has(id)) return false;
          const node = this.repository.node(id);
          return node.online && !node.gamingFlag && (!node.activeLeaseSessionId || node.activeLeaseSessionId === sessionId || input.hardSwap);
        });
        definitions = (ids.length ? ids : configured.slice(0, 2)).map((id) => ({
          ...raceStep, id, label: id.startsWith('node_') ? this.repository.node(id).name : this.repository.engine(id).name,
        }));
      }
      const job = this.repository.saveJob({
        id: makeId('job'), sessionId, parentId: message?.id ?? parentId!, presetId: preset.id,
        kind: media ? 'single' : preset.executionKind, localOnly: session.localOnly || preset.requiresLocalOnlySafe,
        status: 'queued', resultMessageId,
        memoryIds: memories.map((fact) => fact.id), memoryContents: memories.map((fact) => fact.content),
        styleInstruction: styleInstruction(this.repository.styleProfile()), createdAt: now, endedAt: null,
        ...(media ? { mediaForge: media } : {}),
        steps: definitions.map((definition, index) => ({
          id: definition.id, definition, route: null, messageId: preset.executionKind === 'parallelMultimodal' || index === 0 ? resultMessageId : makeId('msg'),
          attempt: 0, cursor: 0, blocks: [], usage: null, latencyMs: null, status: 'queued',
        })),
      });
      const next = this.repository.saveSession({ ...session, activeLeafMessageId: job.parentId, status: 'active', updatedAt: now });
      this.events.sessionUpdated(next, message ?? undefined);
      return { jobId: job.id, messageId: resultMessageId, message, session: next };
    });
    this.schedule(sessionId, result.jobId, input.hardSwap ?? false);
    return result;
  }

  async swapRDMA(sessionId: string, mode: 'softPause' | 'hardSwap', modelId?: string) {
    if (!this.workers.has('node_rdma')) throw new HubError(503, 'No RDMA worker is configured');
    if (this.swappingRDMA) throw new HubError(409, 'An RDMA swap is in progress');
    const owners = this.leases.rdmaSwapOwners(sessionId, modelId);
    const cluster = ['node_rdma', ...rdmaNodes];
    const work = cluster.map((id) => this.participantWork.get(id));
    const gates: (() => void)[] = [];
    let timer: NodeJS.Timeout | undefined;
    this.swappingRDMA = true;
    try {
      if (mode === 'softPause') {
        const checkpoints = owners.flatMap((owner) => {
          const execution = this.active.get(owner);
          if (!execution || ![...execution.participants.values()].some((p) => cluster.includes(p.participantId))) return [];
          const boundary = Promise.withResolvers<void>();
          const gate = Promise.withResolvers<void>();
          execution.checkpoint = () => { boundary.resolve(); return gate.promise; };
          gates.push(() => { execution.checkpoint = undefined; gate.resolve(); });
          return [boundary.promise];
        });
        // A stalled backend may never deliver another frame. Its last committed cursor is still resumable.
        await Promise.race([Promise.all(checkpoints), Promise.all(work),
          new Promise<void>((resolve) => { timer = setTimeout(resolve, 1_000); })]);
      }
      const leases = this.leases.transferRDMA(sessionId, mode === 'softPause' ? 'soft' : 'hard', owners, modelId);
      for (const release of gates.splice(0)) release();
      if (modelId) {
        await Promise.all(work);
        try { await this.leases.changeModel('node_rdma', 'swap', modelId, sessionId); }
        catch (error) {
          this.leases.release(sessionId, 'node_rdma');
          if (error instanceof HubError) throw error;
          throw new HubError(502, 'RDMA model operation failed');
        }
      }
      return { sessionId, mode, leases, modelId: this.repository.node('node_rdma').loadedModelId };
    } finally {
      clearTimeout(timer);
      for (const release of gates) release();
      this.swappingRDMA = false;
    }
  }

  resume(sessionId: string, hardSwap = false) {
    const job = this.repository.openJob(sessionId);
    const result = this.leases.resume(sessionId, job ? { nodeIds: [], engineIds: [] } : undefined, hardSwap);
    if (job) this.schedule(sessionId, job.id, hardSwap);
    return result;
  }

  approve(id: string, decision: 'approved' | 'rejected'): ToolCall {
    return this.repository.transaction(() => {
      const { jobId, stepId } = this.repository.approval(id);
      const job = this.repository.job(jobId);
      const step = job.steps.find((item) => item.id === stepId)!;
      const call = step.blocks.find((item) => item.toolCall?.id === id)?.toolCall;
      if (!call) throw new HubError(409, 'Tool call checkpoint no longer exists');
      if (call.approvalState === decision) return call;
      if (call.approvalState !== 'pending' || !['queued', 'running', 'paused'].includes(job.status) || step.status === 'failed') {
        throw new HubError(409, 'Tool call can no longer be decided');
      }
      call.approvalState = decision;
      call.decidedAt = this.repository.now();
      this.repository.saveJob(job);
      this.persistOutput(job, step);
      this.events.emit(job.id, job.sessionId, step.messageId, 'toolApprovalResolved', { toolCall: call, stepId });
      this.repository.afterCommit(() => this.waiters.get(id)?.());
      return call;
    });
  }

  synthesizeIdleSuggestions(sessionId: string): Suggestion[] {
    const session = this.repository.session(sessionId);
    if (session.status !== 'idle') return [];
    const messages = this.repository.messages(sessionId);
    const assistantMessages = messages.filter((message) => message.role === 'assistant' && message.blocks.length);
    if (!assistantMessages.length) return [];
    const actionPresetId = session.localOnly ? 'preset_rdma_council' : 'preset_council';
    const parentCounts = new Map<string | null, number>();
    for (const message of assistantMessages) parentCounts.set(message.parentId, (parentCounts.get(message.parentId) ?? 0) + 1);
    const branches = [...parentCounts.values()].some((count) => count > 1);
    const id = `suggest_${sessionId}_${branches ? 'compare' : 'review'}`;
    const existing = this.repository.suggestions(sessionId).find((item) => item.id === id);
    if (existing) return [];
    return [this.repository.saveSuggestion({
      id, title: branches ? 'Compare the branches' : 'Review the latest answer',
      summary: branches ? 'Run a council pass from one of the competing answers.' : 'Run a second pass on the latest answer to surface gaps and next steps.',
      sessionId, actionPresetId, dismissed: false, createdAt: this.repository.now(),
    })];
  }

  private schedule(sessionId: string, jobId: string, hardSwap: boolean): void {
    if (this.closed || this.active.has(sessionId)) return;
    const execution: Execution = { controller: new AbortController(), participants: new Map() };
    this.active.set(sessionId, execution);
    const task = Promise.resolve().then(async () => {
      if (execution.controller.signal.aborted) return;
      try {
        const job = this.repository.job(jobId);
        if (job.status !== 'queued') return;
        job.status = 'running';
        this.repository.saveJob(job);
        if (job.kind === 'pipeline') {
          for (const step of job.steps) await this.runStep(job.id, step.id, execution, hardSwap);
        } else {
          await Promise.all(job.steps.map((step) => this.runStep(job.id, step.id, execution, hardSwap)));
        }
        if (!execution.controller.signal.aborted) this.finish(jobId);
      } catch (error) {
        if (!execution.controller.signal.aborted) {
          execution.controller.abort();
          this.finish(jobId, error instanceof HubError ? error.message : 'Could not complete the turn');
        }
      } finally {
        if (this.active.get(sessionId) === execution) this.active.delete(sessionId);
      }
    });
    this.tasks.add(task);
    void task.then(() => this.tasks.delete(task), () => this.tasks.delete(task));
  }

  private candidates(job: Job, step: TurnStep, session: Session): string[] {
    const preferred = step.definition.preferredNodeIds;
    if (job.kind === 'race') return [step.id];
    if (step.definition.mediaOnly) return preferred;
    const selected = [...session.selectedNodeIds, ...session.selectedEngineIds];
    return [...new Set([...preferred.filter((id) => session.selectedNodeIds.includes(id)), ...selected, ...preferred])];
  }

  private reserve(job: Job, step: TurnStep, tried: Set<string>, hardSwap: boolean): Route | null {
    const session = this.repository.session(job.sessionId);
    const localOnly = job.localOnly;
    const previous = step.route?.participantId;
    const hasToolCall = step.blocks.some((item) => item.kind === 'toolCall');
    const candidates = [...new Set([...(previous ? [previous] : []), ...this.candidates(job, step, session)])];
    for (const id of candidates) {
      if (!this.workers.has(id) || tried.has(id) || (hasToolCall && id !== previous)) continue;
      if ([...this.active.get(job.sessionId)!.participants.values()].some((value) => value.participantId === id)) continue;
      if (id.startsWith('eng_')) {
        if (localOnly || step.definition.mediaOnly) continue;
        const engine = this.repository.engine(id);
        const leases = this.leases.acquire(session.id, { nodeIds: [], engineIds: [id] }, { degrade: true, hardSwap });
        if (leases.engineIds.length) return { participantId: id, nodeId: null, nodeName: null, engineId: id, modelId: engine.defaultModel };
        continue;
      }
      const node = this.repository.node(id);
      const loaded = node.availableModels.find((model) => model.id === node.loadedModelId);
      const budget = node.freeMemoryGB + (loaded?.memoryGB ?? 0);
      const required = step.definition.mediaOnly && !job.mediaForge ? (['image', 'video', 'audio'] as const) : [step.definition.capability];
      const compatible = node.availableModels.filter((model) =>
        required.every((capability) => model.capabilities.includes(capability)) && model.memoryGB <= budget &&
        (!job.mediaForge?.modelId || model.id === job.mediaForge.modelId));
      const model = compatible.find((item) => item.id === step.route?.modelId)
        ?? compatible.find((item) => item.id === node.loadedModelId) ?? compatible[0];
      if (!model || (hasToolCall && model.id !== step.route?.modelId)) continue;
      const leases = this.leases.acquire(session.id, { nodeIds: [id], engineIds: [] }, { degrade: true, hardSwap });
      if (leases.nodeIds.length) return { participantId: id, nodeId: id, nodeName: node.name, engineId: null, modelId: model.id };
    }
    return null;
  }

  private async runStep(jobId: string, stepId: string, execution: Execution, hardSwap: boolean): Promise<void> {
    const tried = new Set<string>();
    while (!execution.controller.signal.aborted) {
      const job = this.repository.job(jobId);
      const step = job.steps.find((item) => item.id === stepId)!;
      if (['done', 'failed', 'skipped'].includes(step.status)) return;
      const route = this.reserve(job, step, tried, hardSwap);
      if (!route) {
        step.status = step.blocks.length ? 'failed' : 'skipped';
        this.repository.transaction(() => {
          const discardedBlockIds = step.blocks.filter((item) => item.progress != null &&
            (item.progress < 1 || (job.mediaForge && !step.artifactReady))).map((item) => item.id);
          if (discardedBlockIds.length) {
            step.blocks = step.blocks.filter((item) => !discardedBlockIds.includes(item.id));
            this.persistOutput(job, step);
          }
          this.recordUsage(job, step);
          this.repository.saveJob(job);
          this.events.emit(job.id, job.sessionId, step.messageId, 'jobError', {
            stepId, recoverable: true, discardedBlockIds, reason: 'No compatible participant is available',
          });
        });
        return;
      }
      const controller = new AbortController();
      execution.participants.set(stepId, { participantId: route.participantId, controller });
      const signal = AbortSignal.any([execution.controller.signal, controller.signal]);
      const relatedIds = route.nodeId ? [route.nodeId, ...this.leases.conflictingNodes(route.nodeId)] : [route.participantId];
      const preceding = relatedIds.map((id) => this.participantWork.get(id));
      const work = Promise.withResolvers<void>();
      this.participantWork.set(route.participantId, work.promise);
      try {
        this.repository.transaction(() => {
          const changedRoute = step.route && (step.route.participantId !== route.participantId || step.route.modelId !== route.modelId);
          if (changedRoute) {
            this.recordUsage(job, step);
            step.attempt += 1;
            step.cursor = 0;
            step.blocks = [];
            step.usage = null;
            step.latencyMs = null;
            delete step.artifactReady;
            this.persistOutput(job, step);
            this.events.emit(job.id, job.sessionId, step.messageId, 'jobError', { stepId, recoverable: true, discardPartial: true, reason: 'Turn moved to another participant' });
          }
          step.route = route;
          step.status = 'running';
          this.repository.saveJob(job);
        });
        await Promise.all(preceding);
        signal.throwIfAborted();
        if (route.nodeId) {
          const worker = this.workers.get(route.nodeId);
          if (worker instanceof RogsterMediaForgeWorker) await worker.waitForGaming(signal);
          const node = this.repository.node(route.nodeId);
          await this.leases.changeModel(route.nodeId, node.loadedModelId ? 'swap' : 'load', route.modelId, job.sessionId);
        }
        signal.throwIfAborted();
        await this.consume(jobId, stepId, route, signal, execution);
        signal.throwIfAborted();
        this.repository.transaction(() => {
          const latest = this.repository.job(jobId);
          const completed = latest.steps.find((item) => item.id === stepId)!;
          completed.status = 'done';
          this.recordUsage(latest, completed);
          this.repository.saveJob(latest);
          this.persistOutput(latest, completed);
        });
        return;
      } catch {
        if (execution.controller.signal.aborted) return;
        tried.add(route.participantId);
        this.events.emit(job.id, job.sessionId, step.messageId, 'jobError', {
          stepId, participantId: route.participantId, recoverable: true,
          reason: controller.signal.aborted ? 'Participant became unavailable' : 'Participant could not complete the step',
        });
      } finally {
        work.resolve();
        if (this.participantWork.get(route.participantId) === work.promise) this.participantWork.delete(route.participantId);
        execution.participants.delete(stepId);
        if (!execution.controller.signal.aborted) this.leases.release(job.sessionId, route.participantId);
      }
    }
  }

  private async consume(jobId: string, stepId: string, route: Route, signal: AbortSignal, execution: Execution): Promise<void> {
    for (;;) {
      signal.throwIfAborted();
      const job = this.repository.job(jobId);
      const step = job.steps.find((item) => item.id === stepId)!;
      const approvals = step.blocks.flatMap((item) => item.toolCall ? [item.toolCall] : []);
      const pending = approvals.find((call) => call.approvalState === 'pending');
      if (pending) {
        await this.waitForApproval(pending.id, signal);
        continue;
      }
      const request: WorkerRequest = {
        jobId, sessionId: job.sessionId, messageId: step.messageId, route,
        step: step.definition, attempt: step.attempt, resumeAfter: step.cursor,
        localOnly: job.localOnly,
        history: this.repository.ancestry(job.sessionId, job.parentId),
        previousSteps: job.kind === 'pipeline' ? job.steps.slice(0, job.steps.indexOf(step))
          .filter((item) => item.status === 'done').map((item) => ({ label: item.definition.label, blocks: item.blocks })) : [],
        memories: job.memoryIds.map((id, index) => ({ id, content: job.memoryContents[index] })),
        styleInstruction: job.styleInstruction, approvals,
        ...(job.mediaForge ? { mediaForge: job.mediaForge } : {}),
        ...(step.artifactReady ? { artifactReady: true } : {}),
        ...((route.nodeId === 'node_rdma' || job.mediaForge) && step.cursor ? { checkpoint: step.blocks } : {}),
      };
      const started = performance.now();
      let awaitingApproval = false;
      const worker = this.workers.get(route.participantId)!;
      const workerSignal = worker instanceof RogsterMediaForgeWorker ? signal : AbortSignal.any([signal, AbortSignal.timeout(30 * 60_000)]);
      for await (const frame of worker.run(request, workerSignal)) {
        workerSignal.throwIfAborted();
        awaitingApproval = this.applyFrame(jobId, stepId, frame, performance.now() - started);
        if (execution.checkpoint && route.nodeId && ['node_rdma', ...rdmaNodes].includes(route.nodeId)) {
          await execution.checkpoint();
          workerSignal.throwIfAborted();
        }
        if (awaitingApproval) break;
      }
      workerSignal.throwIfAborted();
      if (!awaitingApproval) return;
    }
  }

  private waitForApproval(id: string, signal: AbortSignal): Promise<void> {
    return new Promise((resolve, reject) => {
      const complete = () => {
        signal.removeEventListener('abort', abort);
        this.waiters.delete(id);
        resolve();
      };
      const abort = () => {
        this.waiters.delete(id);
        reject(signal.reason);
      };
      if (signal.aborted) abort();
      else {
        this.waiters.set(id, complete);
        signal.addEventListener('abort', abort, { once: true });
      }
    });
  }

  private applyFrame(jobId: string, stepId: string, rawFrame: WorkerFrame, latency: number): boolean {
    return this.repository.transaction(() => {
      const frame = object(rawFrame, 'Worker frame');
      const job = this.repository.job(jobId);
      const step = job.steps.find((item) => item.id === stepId)!;
      const seq = integer(frame.seq, 'Worker seq', 1, Number.MAX_SAFE_INTEGER);
      if (seq <= step.cursor) return false;
      if (seq !== step.cursor + 1) throw new Error('Worker stream has a sequence gap');
      const kind = oneOf(frame.kind, 'Worker frame kind', ['token', 'thinking', 'artifactProgress', 'artifactReady', 'toolCall', 'usage']);
      const metadata = { stepId, participantId: step.route!.participantId, attempt: step.attempt };
      let requested = false;
      if (kind === 'usage') {
        const usage = object(frame.usage, 'Usage');
        step.usage = {
          inputTokens: integer(usage.inputTokens ?? 0, 'inputTokens', 0, Number.MAX_SAFE_INTEGER),
          outputTokens: integer(usage.outputTokens ?? 0, 'outputTokens', 0, Number.MAX_SAFE_INTEGER),
          tokensPerSec: number(usage.tokensPerSec ?? 0, 'tokensPerSec', 0, Number.MAX_SAFE_INTEGER),
          mediaRenderSeconds: number(usage.mediaRenderSeconds ?? 0, 'mediaRenderSeconds', 0, Number.MAX_SAFE_INTEGER),
          estimatedCostUsd: number(usage.estimatedCostUsd ?? 0, 'estimatedCostUsd', 0, Number.MAX_SAFE_INTEGER),
        };
      } else if (kind === 'token' || kind === 'thinking') {
        const text = string(frame.text, 'Worker text', 262_144, true);
        const blockKind = kind === 'token' ? 'text' : 'thinking';
        let current = step.blocks.at(-1);
        if (current?.kind !== blockKind) {
          current = { id: makeId('blk'), kind: blockKind, text: '' };
          step.blocks.push(current);
        }
        current.text = (current.text ?? '') + text;
        this.events.emit(job.id, job.sessionId, step.messageId, kind, { ...metadata, text, blockId: current.id });
      } else if (kind === 'toolCall') {
        const input = object(frame.toolCall, 'Tool call');
        const argumentsJson = string(input.argumentsJson, 'argumentsJson', 262_144);
        JSON.parse(argumentsJson);
        const toolCall: ToolCall = {
          id: identifier(input.id, 'Tool call id'), toolName: string(input.toolName, 'toolName'),
          summary: string(input.summary, 'summary', 4096), argumentsJson,
          diffPreview: input.diffPreview == null ? null : string(input.diffPreview, 'diffPreview', 262_144, true),
          approvalState: 'pending', decidedAt: null,
        };
        this.repository.addApproval(toolCall.id, job.id, step.id);
        step.blocks.push({ id: makeId('blk'), kind: 'toolCall', toolCall });
        this.events.emit(job.id, job.sessionId, step.messageId, 'toolApprovalRequested', { ...metadata, toolCall });
        requested = true;
      } else {
        const artifact = block(frame.block);
        if (artifact.kind === 'text' || artifact.kind === 'thinking') throw new Error('Expected an artifact block');
        artifact.sourceNodeId = step.route!.nodeId;
        if (kind === 'artifactReady') {
          artifact.progress = 1;
          if (job.mediaForge) step.artifactReady = true;
        }
        const index = step.blocks.findIndex((item) => item.id === artifact.id || (artifact.artifactId && artifact.artifactId === item.artifactId));
        if (index === -1) step.blocks.push(artifact);
        else {
          artifact.id = step.blocks[index].id;
          step.blocks[index] = { ...step.blocks[index], ...artifact };
        }
        const progress = kind === 'artifactProgress' && frame.progress ? object(frame.progress, 'Media progress') : undefined;
        this.events.emit(job.id, job.sessionId, step.messageId, kind, { ...progress, ...metadata,
          block: index === -1 ? artifact : step.blocks[index] });
      }
      step.cursor = seq;
      step.latencyMs ??= Math.round(latency);
      this.repository.saveJob(job);
      this.persistOutput(job, step);
      return requested;
    });
  }

  private persistOutput(job: Job, step: TurnStep): void {
    const index = job.steps.indexOf(step);
    const earlier = job.kind === 'pipeline' ? job.steps.slice(0, index).findLast((item) => item.status === 'done') : undefined;
    const combined = job.kind === 'parallelMultimodal';
    const primary = combined ? job.steps.find((item) => !item.definition.mediaOnly && item.route) ?? step : step;
    const route = primary.route;
    const label = this.repository.preset(job.presetId).name;
    const message = this.repository.saveMessage({
      id: step.messageId, sessionId: job.sessionId, parentId: earlier?.messageId ?? job.parentId,
      role: 'assistant', branchLabel: job.kind === 'race' || job.kind === 'pipeline' ? `${label} / ${step.definition.label}` : label,
      blocks: combined ? job.steps.flatMap((item) => item.blocks) : step.blocks,
      provenance: route ? {
        nodeId: route.nodeId, nodeName: route.nodeName, modelId: route.modelId, engineId: route.engineId,
        presetId: job.presetId, injectedMemoryIds: job.memoryIds, tokensPerSec: primary.usage?.tokensPerSec ?? null,
        latencyMs: primary.latencyMs,
      } : null,
      createdAt: job.createdAt,
    });
    if (job.status !== 'running' || !message.blocks.length) return;
    const session = this.repository.session(job.sessionId);
    if (session.activeLeafMessageId === message.id) return;
    if (job.kind === 'race' && session.activeLeafMessageId !== job.parentId) return;
    this.events.sessionUpdated(this.repository.saveSession({
      ...session, activeLeafMessageId: message.id, updatedAt: this.repository.now(),
    }));
  }

  private recordUsage(job: Job, step: TurnStep): void {
    if (!step.route || (!step.usage && step.status !== 'done')) return;
    this.repository.addLedgerEntry({ ...zeroUsage, ...step.usage, sessionId: job.sessionId,
      jobId: job.id, stepId: step.id, messageId: step.messageId, participantId: step.route.participantId,
    }, step.attempt);
  }

  private finish(jobId: string, failure?: string): void {
    this.repository.transaction(() => {
      const job = this.repository.job(jobId);
      if (job.status !== 'running') return;
      const done = job.steps.filter((step) => step.status === 'done');
      const leaf = job.kind === 'pipeline' ? done.at(-1) : done[0];
      const now = this.repository.now();
      job.status = leaf && !failure ? 'completed' : 'failed';
      job.endedAt = now;
      if (leaf) job.resultMessageId = leaf.messageId;
      for (const step of job.steps) this.recordUsage(job, step);
      this.repository.saveJob(job);
      const session = this.repository.saveSession({ ...this.repository.session(job.sessionId), status: 'idle',
        activeLeafMessageId: leaf?.messageId ?? job.parentId, updatedAt: now });
      this.leases.release(job.sessionId);
      const suggestions = this.synthesizeIdleSuggestions(job.sessionId);
      this.events.emit(jobId, job.sessionId, leaf?.messageId ?? null, job.status === 'completed' ? 'jobCompleted' : 'jobError', {
        session, suggestions, ledger: this.repository.ledger(job.sessionId),
        messageIds: [...new Set(done.map((step) => step.messageId))], degraded: done.length < job.steps.length,
        ...(job.status === 'failed' ? { reason: failure ?? 'No participant completed the turn', recoverable: false } : {}),
      });
      this.events.sessionUpdated(session);
    });
  }

  async close(): Promise<void> {
    this.closed = true;
    for (const sessionId of this.active.keys()) this.leases.pause(sessionId, 'soft');
    this.unsubscribe();
    await Promise.allSettled(this.tasks);
  }
}
