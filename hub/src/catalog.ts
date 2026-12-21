import type { Blueprint, Capability, ComputeNode, Engine, ModelDescriptor, Preset } from './types.ts';

function model(id: string, name: string, memoryGB: number, capabilities: Capability[], cachedOnDisk = true): ModelDescriptor {
  return { id, name, memoryGB, cachedOnDisk, capabilities };
}

const qwenSmall = model('qwen4-small', 'Qwen4 Small', 3, ['chat', 'reasoning']);
const qwen32 = model('qwen3-32b-q4', 'Qwen3 32B Q4', 20, ['chat', 'reasoning', 'code']);
const qwenCoder = model('qwen3-coder-30b-q4', 'Qwen3 Coder 30B Q4', 19, ['chat', 'code']);

function node(id: string, name: string, kind: ComputeNode['kind'], memory: number, models: ModelDescriptor[]): ComputeNode {
  return {
    id, name, kind, online: true, totalMemoryGB: memory, freeMemoryGB: memory,
    rdmaLinkActive: false, gamingFlag: false, loadedModelId: null,
    availableModels: models, autoUnloadIdleMinutes: 15, activeLeaseSessionId: null,
  };
}

export const nodes = [
  { ...node('node_studio', 'Mac Studio M5 Max', 'macStudio', 36, [qwen32, qwenCoder]), memoryBandwidthGBps: 460, rdmaLinkActive: true },
  { ...node('node_m5pro', '16" MacBook Pro M5 Pro', 'macBookPro', 64, [qwenCoder, qwen32]), rdmaLinkActive: true },
  { ...node('node_rdma', 'TB5 RDMA Cluster', 'rdmaCluster', 100, [model('deepseek-r1-70b-q4', 'DeepSeek R1 70B Q4', 46, ['chat', 'reasoning', 'code']), qwen32]), rdmaLinkActive: true, rdmaSubnet: '10.77.77.x' },
  node('node_rogster', 'ROGSTER PC (RTX 4070 Super)', 'pcGpu', 12, [model('rogster-media-forge', 'ROGSTER Media Forge', 10, ['image', 'video', 'audio']), model('flux-schnell-q4', 'FLUX Schnell Q4', 8, ['image'], false)]),
  node('node_m1', '13" M1 MacBook Pro', 'hub', 8, [qwenSmall]),
  node('node_ipad', '13" iPad Pro M4', 'ipad', 8, [qwenSmall]),
  node('node_duo', 'iPhone Duo', 'iphoneDuo', 8, [qwenSmall]),
];

function engine(id: string, name: string, provider: string, defaultModel: string): Engine {
  return {
    id, name, provider, defaultModel, availability: 'free', busySessionId: null,
    weeklyQuotaPercentUsed: 0, resetAt: null, chinaPeakActive: false, localOnlyBlocked: true,
  };
}

export const engines = [
  engine('eng_codex_plus', 'ChatGPT Codex (Plus)', 'OpenAI', 'codex'),
  engine('eng_codex_biz1', 'ChatGPT Codex (biz1)', 'OpenAI', 'codex'),
  engine('eng_codex_biz2', 'ChatGPT Codex (biz2)', 'OpenAI', 'codex'),
  engine('eng_claude_code', 'Claude Code', 'Anthropic', 'claude-code'),
  engine('eng_deepseek_flash', 'DeepSeek', 'DeepSeek', 'deepseek-flash'),
  engine('eng_agy', 'Gemini Antigravity (agy)', 'Google', 'agy'),
  engine('eng_grok_build', 'Grok / Grok Bot / Grok Build', 'xAI', 'grok-build'),
];

const chinaClock = new Intl.DateTimeFormat('en-US', {
  timeZone: 'Asia/Shanghai', weekday: 'short', hour: 'numeric', hourCycle: 'h23',
});

export function isChinaPeakHours(date: Date = new Date()): boolean {
  if (!Number.isFinite(date.getTime())) return false;
  const parts = chinaClock.formatToParts(date);
  const weekday = parts.find((part) => part.type === 'weekday')?.value;
  const hour = Number(parts.find((part) => part.type === 'hour')?.value);
  return weekday !== 'Sat' && weekday !== 'Sun' && hour >= 9 && hour < 21;
}

const studio = ['node_studio', 'node_m5pro', 'node_m1', 'node_ipad', 'node_duo'];
const reasoning = ['node_rdma', ...studio];
export const presets: Preset[] = [
  { id: 'preset_daily_brain', name: 'Daily Brain', executionKind: 'single', requiresLocalOnlySafe: false,
    steps: [{ id: 'answer', label: 'Answer', capability: 'chat', preferredNodeIds: studio }] },
  { id: 'preset_rdma_council', name: 'RDMA Heavy Reasoning', executionKind: 'single', requiresLocalOnlySafe: true,
    steps: [{ id: 'reason', label: 'Heavy Reasoning', capability: 'reasoning', preferredNodeIds: reasoning }] },
  { id: 'preset_council', name: 'Draft -> Critique -> Synthesize Council', executionKind: 'pipeline', requiresLocalOnlySafe: false,
    steps: [
      { id: 'draft', label: 'Draft', capability: 'chat', preferredNodeIds: studio },
      { id: 'critique', label: 'Critique', capability: 'reasoning', preferredNodeIds: ['node_m5pro', ...reasoning.filter((id) => id !== 'node_m5pro')] },
      { id: 'synthesize', label: 'Synthesize', capability: 'chat', preferredNodeIds: studio },
    ] },
  { id: 'preset_media_forge', name: 'Parallel Media Forge', executionKind: 'parallelMultimodal', requiresLocalOnlySafe: false,
    steps: [
      { id: 'text', label: 'Text', capability: 'chat', preferredNodeIds: studio },
      { id: 'media', label: 'Media', capability: 'image', preferredNodeIds: ['node_rogster'], mediaOnly: true },
    ] },
  { id: 'preset_race', name: 'Side-by-Side Race', executionKind: 'race', requiresLocalOnlySafe: false,
    steps: [{ id: 'compare', label: 'Compare', capability: 'chat', preferredNodeIds: studio }] },
];

export const blueprints: Blueprint[] = [
  { id: 'bp_app_sprint', name: 'App Sprint', presetId: 'preset_council', mode: 'orchestrated', localOnly: false,
    selectedNodeIds: ['node_studio', 'node_m5pro'], selectedEngineIds: ['eng_codex_plus'], memoryScope: 'appDev' },
  { id: 'bp_media_lab', name: 'Media Lab', presetId: 'preset_media_forge', mode: 'orchestrated', localOnly: false,
    selectedNodeIds: ['node_studio', 'node_rogster'], selectedEngineIds: [], memoryScope: 'project' },
  { id: 'bp_private_think', name: 'Private Think', presetId: 'preset_daily_brain', mode: 'orchestrated', localOnly: true,
    selectedNodeIds: studio, selectedEngineIds: [], memoryScope: 'personal' },
  { id: 'bp_rdma_deep_council', name: 'RDMA Deep Council', presetId: 'preset_rdma_council', mode: 'orchestrated', localOnly: false,
    selectedNodeIds: reasoning, selectedEngineIds: [], memoryScope: 'project' },
];
