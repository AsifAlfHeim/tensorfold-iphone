export const statuses = ['active', 'paused', 'idle', 'archived'] as const;
export const modes = ['orchestrated', 'race'] as const;
export const scopes = ['global', 'appDev', 'personal', 'project'] as const;
export const roles = ['controller', 'stage', 'mirror'] as const;
export const blockKinds = ['text', 'thinking', 'image', 'video', 'audio', 'codeDiff', 'file', 'toolCall'] as const;
export const capabilities = ['chat', 'reasoning', 'vision', 'image', 'video', 'audio', 'code'] as const;
export type Scope = typeof scopes[number];
export type CompanionRole = typeof roles[number];
export type Capability = typeof capabilities[number];
export type ApprovalState = 'pending' | 'approved' | 'rejected';
export interface ToolCall {
  id: string;
  toolName: string;
  summary: string;
  argumentsJson: string;
  diffPreview?: string | null;
  approvalState: ApprovalState;
  decidedAt: string | null;
}
export interface Block {
  id: string;
  kind: typeof blockKinds[number];
  artifactId?: string | null;
  text?: string | null;
  mimeType?: string | null;
  sourceNodeId?: string | null;
  sourceNodeUrl?: string | null;
  localCachePath?: string | null;
  previewUrl?: string | null;
  hlsUrl?: string | null;
  progress?: number | null;
  toolCall?: ToolCall | null;
}
export const mediaForgeKinds = ['image', 'video', 'audio'] as const;
export type MediaForgeKind = typeof mediaForgeKinds[number];
export interface MediaForgeRequest {
  sessionId: string;
  prompt: string;
  kind: MediaForgeKind;
  aspectRatio?: '1:1' | '16:9' | '9:16' | '4:3';
  durationSeconds?: number;
  voicePreset?: string;
  modelId?: string;
}
export interface MediaForgeProgress {
  jobId: string;
  artifactId: string;
  kind: MediaForgeKind;
  step: number;
  totalSteps: number;
  progress: number;
  etaSeconds: number;
  vramUsedGB: number;
  vramTotalGB: 12;
  previewUrl: string | null;
  previewDataBase64: string | null;
  pausedForGaming: boolean;
}
export interface GamingFlagStatus {
  active: boolean;
  source: 'flagFile' | 'manual' | 'process';
  pausedJobIds: string[];
  bannerText: string | null;
  updatedAt: string;
}
export interface RDMAClusterTelemetry {
  clusterNodeId: 'node_rdma';
  subnet: string;
  tb5LinkState: 'connected' | 'degraded' | 'disconnected';
  tb5BandwidthGbps: number;
  combinedTotalMemoryGB: 100;
  combinedUsedMemoryGB: number;
  combinedFreeMemoryGB: number;
  studioMemoryUsedGB: number;
  studioMemoryTotalGB: 36;
  m5ProMemoryUsedGB: number;
  m5ProMemoryTotalGB: 64;
  loadedModelId: string | null;
  tokensPerSec: number;
  autoUnloadRemainingSeconds: number | null;
  exclusiveLeaseSessionId: string | null;
  lockedPeerNodeIds: string[];
  updatedAt: string;
}
export interface Session {
  id: string;
  title: string;
  status: typeof statuses[number];
  mode: typeof modes[number];
  localOnly: boolean;
  presetId: string;
  blueprintId: string | null;
  activeLeafMessageId: string | null;
  selectedNodeIds: string[];
  selectedEngineIds: string[];
  companionRoles: Record<string, CompanionRole>;
  createdAt: string;
  updatedAt: string;
}
export interface Provenance {
  nodeId: string | null;
  nodeName: string | null;
  modelId: string | null;
  presetId: string;
  engineId: string | null;
  injectedMemoryIds: string[];
  tokensPerSec: number | null;
  latencyMs: number | null;
}
export interface Message {
  id: string;
  sessionId: string;
  parentId: string | null;
  role: 'user' | 'assistant' | 'system' | 'tool';
  branchLabel: string | null;
  blocks: Block[];
  provenance: Provenance | null;
  createdAt: string;
}
export interface MemoryFact {
  id: string;
  scope: Scope;
  content: string;
  confidence: number;
  sourceMessageId: string | null;
  pinned: boolean;
  createdAt: string;
  updatedAt: string;
}
export interface StyleProfile {
  brevity: 'concise' | 'balanced' | 'detailed';
  directness: number;
  preferTables: boolean;
  preferCodeFirst: boolean;
  toneNotes: string[];
  updatedAt: string;
}
export interface Suggestion {
  id: string;
  title: string;
  summary: string;
  sessionId: string;
  actionPresetId: string;
  dismissed: boolean;
  createdAt: string;
}
export interface ModelDescriptor {
  id: string;
  name: string;
  memoryGB: number;
  cachedOnDisk: boolean;
  capabilities: Capability[];
}
export interface ComputeNode {
  id: string;
  name: string;
  kind: 'macStudio' | 'macBookPro' | 'rdmaCluster' | 'pcGpu' | 'hub' | 'ipad' | 'iphoneDuo';
  online: boolean;
  totalMemoryGB: number;
  freeMemoryGB: number;
  rdmaLinkActive: boolean;
  gamingFlag: boolean;
  loadedModelId: string | null;
  availableModels: ModelDescriptor[];
  autoUnloadIdleMinutes: number | null;
  activeLeaseSessionId: string | null;
  memoryBandwidthGBps?: number;
  rdmaSubnet?: string;
}
export interface Engine {
  id: string;
  name: string;
  provider: string;
  defaultModel: string;
  availability: 'free' | 'busy' | 'peakHours' | 'quotaLow' | 'offline';
  busySessionId: string | null;
  weeklyQuotaPercentUsed: number;
  resetAt: string | null;
  chinaPeakActive: boolean;
  localOnlyBlocked: true;
}
export interface PresetStep {
  id: string;
  label: string;
  capability: Capability;
  preferredNodeIds: string[];
  mediaOnly?: boolean;
}
export interface Preset {
  id: string;
  name: string;
  executionKind: 'single' | 'pipeline' | 'parallelMultimodal' | 'race';
  steps: PresetStep[];
  requiresLocalOnlySafe: boolean;
}
export interface Blueprint {
  id: string;
  name: string;
  presetId: string;
  mode: Session['mode'];
  localOnly: boolean;
  selectedNodeIds: string[];
  selectedEngineIds: string[];
  memoryScope: Scope;
}
export interface Usage {
  inputTokens: number;
  outputTokens: number;
  tokensPerSec: number;
  mediaRenderSeconds: number;
  estimatedCostUsd: number;
}
export interface LedgerEntry extends Usage {
  sessionId: string;
  messageId: string;
  jobId: string;
  stepId: string;
  participantId: string;
}
export type EventKind = 'token' | 'thinking' | 'artifactProgress' | 'artifactReady' |
  'toolApprovalRequested' | 'toolApprovalResolved' | 'nodeTelemetry' | 'leaseUpdated' |
  'sessionUpdated' | 'jobCompleted' | 'jobPaused' | 'jobError';
export interface HubEvent {
  jobId: string;
  seq: number;
  sessionId: string | null;
  messageId: string | null;
  kind: EventKind;
  payload: unknown;
  timestamp: string;
}
export interface Route {
  participantId: string;
  nodeId: string | null;
  nodeName: string | null;
  engineId: string | null;
  modelId: string;
}
export interface TurnStep {
  id: string;
  definition: PresetStep;
  route: Route | null;
  messageId: string;
  attempt: number;
  cursor: number;
  blocks: Block[];
  usage: Usage | null;
  latencyMs: number | null;
  artifactReady?: boolean;
  status: 'queued' | 'running' | 'done' | 'skipped' | 'failed';
}
export interface Job {
  id: string;
  sessionId: string;
  parentId: string;
  presetId: string;
  localOnly: boolean;
  kind: Preset['executionKind'];
  status: 'queued' | 'running' | 'paused' | 'completed' | 'failed';
  resultMessageId: string;
  memoryIds: string[];
  memoryContents: string[];
  styleInstruction: string;
  steps: TurnStep[];
  mediaForge?: MediaForgeRequest;
  createdAt: string;
  endedAt: string | null;
}
export class HubError extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}
