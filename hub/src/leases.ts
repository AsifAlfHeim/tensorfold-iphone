import type { HubRepository } from './db.ts';
import type { EventBus } from './events.ts';
import { HubError } from './types.ts';
import type { ComputeNode, Engine, Session } from './types.ts';

export interface Selection { nodeIds: string[]; engineIds: string[] }
export interface LeaseResult extends Selection { unavailable: { participantId: string; reason: string }[] }
type ModelAction = 'load' | 'swap' | 'unload';
export type ModelController = (nodeId: string, action: ModelAction, modelId: string | null) => Promise<void>;
const rdmaNodes = ['node_studio', 'node_m5pro'];

export class LeaseManager {
  readonly repository: HubRepository;
  private readonly events: EventBus;
  private readonly modelController?: ModelController;
  private readonly modelOperations = new Set<string>();
  private readonly interruptions = new Set<(sessionId: string, participantId?: string) => void>();

  constructor(repository: HubRepository, events: EventBus, modelController?: ModelController) {
    this.repository = repository;
    this.events = events;
    this.modelController = modelController;
  }

  onInterrupt(listener: (sessionId: string, participantId?: string) => void): () => void {
    this.interruptions.add(listener);
    return () => { this.interruptions.delete(listener); };
  }

  private interrupt(sessionId: string, participantId?: string): void {
    this.repository.afterCommit(() => {
      for (const listener of this.interruptions) listener(sessionId, participantId);
    });
  }

  snapshot(): { nodes: Record<string, string | null>; engines: Record<string, string | null> } {
    return {
      nodes: Object.fromEntries(this.repository.nodes().map((node) => [node.id, node.activeLeaseSessionId])),
      engines: Object.fromEntries(this.repository.engines().map((engine) => [engine.id, engine.busySessionId])),
    };
  }

  private changed(sessionId: string, reason: string): void {
    this.events.emit(`system_${sessionId}`, sessionId, null, 'leaseUpdated', { ...this.snapshot(), reason });
  }

  private telemetry(node: ComputeNode): void {
    this.events.emit('system_cluster', null, null, 'nodeTelemetry', { node });
  }

  conflictingNodes(id: string): string[] {
    if (id === 'node_rdma') return rdmaNodes;
    return rdmaNodes.includes(id) ? ['node_rdma'] : [];
  }

  private nodeProblem(node: ComputeNode, checkModelOperation = true): string | null {
    if (!node.online) return 'offline';
    if (node.gamingFlag) return 'gaming';
    if (checkModelOperation && [node.id, ...this.conflictingNodes(node.id)].some((id) => this.modelOperations.has(id))) {
      return 'changing model';
    }
    if (node.id === 'node_rdma' && (!node.rdmaLinkActive || rdmaNodes.some((id) => {
      const peer = this.repository.node(id);
      return !peer.online || !peer.rdmaLinkActive;
    }))) return 'RDMA link unavailable';
    return null;
  }

  acquire(sessionId: string, selection: Selection, options: { degrade?: boolean; hardSwap?: boolean } = {}): LeaseResult {
    return this.repository.transaction(() => {
      const session = this.repository.session(sessionId);
      if (session.status === 'paused' || session.status === 'archived') {
        throw new HubError(409, `Session is ${session.status}`);
      }
      if (session.localOnly && selection.engineIds.length) {
        throw new HubError(403, 'Local-Only sessions cannot lease cloud or CLI engines');
      }
      const result: LeaseResult = { nodeIds: [], engineIds: [], unavailable: [] };
      const displaced = new Set<string>();
      const check = (participantId: string, reason: string | null, owners: (string | null)[]): boolean => {
        if (!reason) {
          for (const owner of owners) {
            if (!owner || owner === sessionId) continue;
            if (options.hardSwap) displaced.add(owner);
            else reason = `busy (${owner})`;
          }
        }
        if (!reason) return true;
        if (!options.degrade) throw new HubError(409, `${participantId} is ${reason}`);
        result.unavailable.push({ participantId, reason });
        return false;
      };
      for (const id of new Set(selection.nodeIds)) {
        const node = this.repository.node(id);
        const conflicts = this.conflictingNodes(id).map((peer) => this.repository.node(peer));
        const hasLocalConflict = conflicts.some((peer) => result.nodeIds.includes(peer.id) || peer.activeLeaseSessionId === sessionId);
        if (check(id, hasLocalConflict ? 'already reserved through an RDMA peer' : this.nodeProblem(node),
          [node.activeLeaseSessionId, ...conflicts.map((peer) => peer.activeLeaseSessionId)])) result.nodeIds.push(id);
      }
      for (const id of new Set(selection.engineIds)) {
        const engine = this.repository.engine(id);
        const reason = engine.availability === 'offline' ? 'offline' : engine.weeklyQuotaPercentUsed >= 100 ? 'quota exhausted' : null;
        if (check(id, reason, [engine.busySessionId])) result.engineIds.push(id);
      }
      for (const owner of displaced) this.pause(owner, 'hard', sessionId);
      let changed = false;
      for (const id of result.nodeIds) {
        const node = this.repository.node(id);
        if (node.activeLeaseSessionId === sessionId) continue;
        this.repository.saveNode({ ...node, activeLeaseSessionId: sessionId }, true);
        changed = true;
      }
      for (const id of result.engineIds) {
        const engine = this.repository.engine(id);
        if (engine.busySessionId === sessionId) continue;
        this.repository.updateEngine(engine.id, { busySessionId: sessionId });
        changed = true;
      }
      if (changed) this.changed(sessionId, 'acquired');
      return result;
    });
  }

  release(sessionId: string, only?: string): void {
    this.repository.transaction(() => {
      let changed = false;
      for (const node of this.repository.nodes()) {
        if (node.activeLeaseSessionId !== sessionId || (only && node.id !== only)) continue;
        this.repository.saveNode({ ...node, activeLeaseSessionId: null }, true);
        changed = true;
      }
      for (const engine of this.repository.engines()) {
        if (engine.busySessionId !== sessionId || (only && engine.id !== only)) continue;
        this.repository.updateEngine(engine.id, { busySessionId: null });
        changed = true;
      }
      if (changed) this.changed(sessionId, 'released');
    });
  }

  pause(sessionId: string, mode: 'soft' | 'hard', swappedTo?: string): Session {
    return this.repository.transaction(() => {
      const current = this.repository.session(sessionId);
      if (current.status === 'archived') throw new HubError(409, 'An archived session cannot be paused');
      if (current.status === 'paused') return current;
      const job = this.repository.openJob(sessionId);
      if (job) {
        job.status = 'paused';
        this.repository.saveJob(job);
        this.events.emit(job.id, sessionId, job.resultMessageId, 'jobPaused', { mode, swappedTo: swappedTo ?? null });
      }
      const session = this.repository.saveSession({ ...current, status: 'paused', updatedAt: this.repository.now() });
      this.interrupt(sessionId);
      this.release(sessionId);
      this.events.sessionUpdated(session);
      return session;
    });
  }

  resume(sessionId: string, selection?: Selection, hardSwap = false): { session: Session; leases: LeaseResult } {
    return this.repository.transaction(() => {
      const current = this.repository.session(sessionId);
      if (current.status === 'archived') throw new HubError(409, 'An archived session cannot be resumed');
      const job = this.repository.openJob(sessionId);
      if (job?.status === 'paused') {
        job.status = 'queued';
        this.repository.saveJob(job);
      }
      const session = this.repository.saveSession({ ...current, status: 'active', updatedAt: this.repository.now() });
      const leases = this.acquire(sessionId, selection ?? {
        nodeIds: current.selectedNodeIds, engineIds: current.selectedEngineIds,
      }, { degrade: true, hardSwap });
      this.events.sessionUpdated(session);
      return { session, leases };
    });
  }

  setNodeTelemetry(id: string, patch: Partial<Pick<ComputeNode, 'online' | 'gamingFlag' | 'rdmaLinkActive' | 'freeMemoryGB'>>): ComputeNode {
    return this.repository.transaction(() => {
      const node = this.repository.node(id);
      if (patch.freeMemoryGB !== undefined && patch.freeMemoryGB > node.totalMemoryGB) {
        throw new HubError(400, 'freeMemoryGB exceeds totalMemoryGB');
      }
      const updated = this.repository.saveNode({ ...node, ...patch });
      this.telemetry(updated);
      for (const participantId of [id, ...this.conflictingNodes(id)]) {
        const affected = this.repository.node(participantId);
        if (!affected.activeLeaseSessionId || !this.nodeProblem(affected, false)) continue;
        this.release(affected.activeLeaseSessionId, participantId);
        this.interrupt(affected.activeLeaseSessionId, participantId);
      }
      return this.repository.node(id);
    });
  }

  setEngineTelemetry(id: string, patch: Partial<Pick<Engine, 'availability' | 'weeklyQuotaPercentUsed' | 'resetAt'>>): Engine {
    return this.repository.transaction(() => {
      const engine = this.repository.updateEngine(id, patch);
      if (engine.busySessionId && (engine.availability === 'offline' || engine.weeklyQuotaPercentUsed >= 100)) {
        this.release(engine.busySessionId, id);
        this.interrupt(engine.busySessionId, id);
      }
      const updated = this.repository.engine(id);
      this.events.emit('system_cluster', null, null, 'nodeTelemetry', { engine: updated });
      return updated;
    });
  }

  setPolicy(id: string, autoUnloadIdleMinutes: number | null): ComputeNode {
    return this.repository.transaction(() => {
      const node = this.repository.saveNode({ ...this.repository.node(id), autoUnloadIdleMinutes });
      this.telemetry(node);
      return node;
    });
  }

  async changeModel(id: string, action: ModelAction, modelId: string | null, sessionId?: string): Promise<ComputeNode> {
    const node = this.repository.node(id);
    const problem = this.nodeProblem(node);
    if (problem) throw new HubError(409, `${id} is ${problem}`);
    if (node.activeLeaseSessionId && node.activeLeaseSessionId !== sessionId) throw new HubError(409, `${id} is leased`);
    if (sessionId && node.activeLeaseSessionId !== sessionId) throw new HubError(409, `${id} lease was released`);
    if (this.conflictingNodes(id).some((peer) => this.repository.node(peer).activeLeaseSessionId)) {
      throw new HubError(409, `${id} is reserved through an RDMA peer`);
    }
    if (action === 'load' && node.loadedModelId && node.loadedModelId !== modelId) {
      throw new HubError(409, 'Use swap to replace a loaded model');
    }
    const nextModel = action === 'unload' ? null : node.availableModels.find((model) => model.id === modelId);
    if (nextModel === undefined) throw new HubError(404, `Model ${modelId} is unavailable on ${id}`);
    const previousModel = node.availableModels.find((model) => model.id === node.loadedModelId);
    const budget = Math.min(node.totalMemoryGB, node.freeMemoryGB + (previousModel?.memoryGB ?? 0));
    if (nextModel && nextModel.memoryGB > budget) throw new HubError(409, `Insufficient memory on ${id}`);
    if ((nextModel?.id ?? null) === node.loadedModelId) return node;
    this.modelOperations.add(id);
    try {
      await this.modelController?.(id, action, nextModel?.id ?? null);
      return this.repository.transaction(() => {
        const latest = this.repository.node(id);
        const freeMemoryGB = Math.min(latest.totalMemoryGB,
          Math.max(0, latest.freeMemoryGB + (previousModel?.memoryGB ?? 0) - (nextModel?.memoryGB ?? 0)));
        const updated = this.repository.saveNode({ ...latest, loadedModelId: nextModel?.id ?? null, freeMemoryGB,
          availableModels: latest.availableModels.map((model) => model.id === nextModel?.id ? { ...model, cachedOnDisk: true } : model),
        }, true);
        this.telemetry(updated);
        return updated;
      });
    } finally {
      this.modelOperations.delete(id);
    }
  }

  async autoUnloadIdleModels(): Promise<ComputeNode[]> {
    const now = this.repository.clock().getTime();
    const eligible = this.repository.nodes().filter((node) => node.loadedModelId && !node.activeLeaseSessionId &&
      node.autoUnloadIdleMinutes !== null && !this.nodeProblem(node) &&
      now - Date.parse(this.repository.nodeActivity(node.id)) >= node.autoUnloadIdleMinutes * 60_000);
    const results = await Promise.allSettled(eligible.map((node) => this.changeModel(node.id, 'unload', null)));
    return results.flatMap((result) => result.status === 'fulfilled' ? [result.value] : []);
  }
}
