import { randomUUID } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { blueprints, engines, isChinaPeakHours, nodes, presets } from './catalog.ts';
import { HubError } from './types.ts';
import type {
  Blueprint, ComputeNode, Engine, EventKind, HubEvent, Job, LedgerEntry, MemoryFact,
  Message, Preset, Session, StyleProfile, Suggestion, Usage,
} from './types.ts';

export { isChinaPeakHours } from './catalog.ts';
export const makeId = (prefix: string): string => `${prefix}_${randomUUID()}`;
export const utcTimestamp = (date: Date): string => date.toISOString().replace(/\.\d{3}Z$/, 'Z');
type EntityTable = 'sessions' | 'nodes' | 'engines' | 'presets' | 'blueprints';
type DataRow = { data: string };
type EventRow = {
  event_id: number; job_id: string; seq: number; session_id: string | null;
  message_id: string | null; kind: EventKind; payload: string; timestamp: string;
};
const decode = <T>(row: DataRow): T => JSON.parse(row.data) as T;

export class HubRepository {
  readonly db: DatabaseSync;
  readonly clock: () => Date;
  private commitCallbacks: (() => void)[] | null = null;

  constructor(path = ':memory:', clock = () => new Date()) {
    this.db = new DatabaseSync(path);
    this.clock = clock;
    this.db.exec('PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL;');
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data))) STRICT;
      CREATE TABLE IF NOT EXISTS nodes (id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data)), activity_at TEXT NOT NULL) STRICT;
      CREATE TABLE IF NOT EXISTS engines (id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data))) STRICT;
      CREATE TABLE IF NOT EXISTS presets (id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data))) STRICT;
      CREATE TABLE IF NOT EXISTS blueprints (id TEXT PRIMARY KEY, data TEXT NOT NULL CHECK(json_valid(data))) STRICT;
      CREATE TABLE IF NOT EXISTS messages (
        id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id), parent_id TEXT,
        data TEXT NOT NULL CHECK(json_valid(data)), UNIQUE(session_id, id),
        FOREIGN KEY(session_id, parent_id) REFERENCES messages(session_id, id)
      ) STRICT;
      CREATE INDEX IF NOT EXISTS messages_by_session ON messages(session_id);
      CREATE TABLE IF NOT EXISTS memories (
        id TEXT PRIMARY KEY, scope TEXT NOT NULL CHECK(scope IN ('global', 'appDev', 'personal', 'project')),
        source_message_id TEXT REFERENCES messages(id), data TEXT NOT NULL CHECK(json_valid(data))
      ) STRICT;
      CREATE INDEX IF NOT EXISTS memories_by_scope ON memories(scope);
      CREATE TABLE IF NOT EXISTS style_profile (id INTEGER PRIMARY KEY CHECK(id = 1), data TEXT NOT NULL CHECK(json_valid(data))) STRICT;
      CREATE TABLE IF NOT EXISTS proactive_suggestions (
        id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
        action_preset_id TEXT NOT NULL REFERENCES presets(id), data TEXT NOT NULL CHECK(json_valid(data))
      ) STRICT;
      CREATE INDEX IF NOT EXISTS suggestions_by_session ON proactive_suggestions(session_id);
      CREATE TABLE IF NOT EXISTS jobs (
        id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id), status TEXT NOT NULL,
        data TEXT NOT NULL CHECK(json_valid(data))
      ) STRICT;
      CREATE UNIQUE INDEX IF NOT EXISTS open_job_per_session ON jobs(session_id) WHERE status IN ('queued', 'running', 'paused');
      CREATE TABLE IF NOT EXISTS approvals (id TEXT PRIMARY KEY, job_id TEXT NOT NULL REFERENCES jobs(id), step_id TEXT NOT NULL) STRICT;
      CREATE TABLE IF NOT EXISTS ledger_entries (
        job_id TEXT NOT NULL REFERENCES jobs(id), step_id TEXT NOT NULL, attempt INTEGER NOT NULL,
        session_id TEXT NOT NULL REFERENCES sessions(id), data TEXT NOT NULL CHECK(json_valid(data)),
        PRIMARY KEY(job_id, step_id, attempt)
      ) STRICT;
      CREATE INDEX IF NOT EXISTS ledger_by_session ON ledger_entries(session_id);
      CREATE TABLE IF NOT EXISTS events (
        event_id INTEGER PRIMARY KEY, job_id TEXT NOT NULL, seq INTEGER NOT NULL,
        session_id TEXT REFERENCES sessions(id), message_id TEXT, kind TEXT NOT NULL,
        payload TEXT NOT NULL CHECK(json_valid(payload)), timestamp TEXT NOT NULL, UNIQUE(job_id, seq)
      ) STRICT;
      CREATE INDEX IF NOT EXISTS events_by_session ON events(session_id, event_id);
    `);
    this.transaction(() => {
      for (const item of nodes) {
        this.db.prepare('INSERT OR IGNORE INTO nodes (id, data, activity_at) VALUES (?, ?, ?)')
          .run(item.id, JSON.stringify(item), this.clock().toISOString());
      }
      for (const item of engines) this.seed('engines', item);
      for (const item of presets) this.seed('presets', item);
      for (const item of blueprints) this.seed('blueprints', item);
      this.db.prepare('INSERT OR IGNORE INTO style_profile VALUES (1, ?)').run(JSON.stringify({
        brevity: 'balanced', directness: 0.5, preferTables: false, preferCodeFirst: false,
        toneNotes: [], updatedAt: this.now(),
      }));
    });
  }

  now(): string { return utcTimestamp(this.clock()); }
  close(): void { this.db.close(); }

  transaction<T>(action: () => T): T {
    if (this.commitCallbacks) return action();
    this.db.exec('BEGIN IMMEDIATE');
    const callbacks: (() => void)[] = [];
    this.commitCallbacks = callbacks;
    let result: T;
    try {
      result = action();
      this.db.exec('COMMIT');
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    } finally {
      this.commitCallbacks = null;
    }
    for (const callback of callbacks) callback();
    return result;
  }

  afterCommit(callback: () => void): void {
    if (this.commitCallbacks) this.commitCallbacks.push(callback);
    else callback();
  }

  private seed(table: Exclude<EntityTable, 'nodes'>, item: { id: string }): void {
    this.db.prepare(`INSERT OR IGNORE INTO ${table} VALUES (?, ?)`).run(item.id, JSON.stringify(item));
  }

  private all<T>(table: EntityTable): T[] {
    return (this.db.prepare(`SELECT data FROM ${table} ORDER BY rowid`).all() as DataRow[]).map(decode<T>);
  }

  private find<T>(table: EntityTable, id: string, label: string): T {
    const row = this.db.prepare(`SELECT data FROM ${table} WHERE id = ?`).get(id) as DataRow | undefined;
    if (!row) throw new HubError(404, `${label} ${id} was not found`);
    return decode<T>(row);
  }

  sessions(): Session[] { return this.all<Session>('sessions'); }
  session(id: string): Session { return this.find<Session>('sessions', id, 'Session'); }
  saveSession(session: Session): Session {
    this.db.prepare(`INSERT INTO sessions VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data`)
      .run(session.id, JSON.stringify(session));
    return session;
  }

  nodes(): ComputeNode[] { return this.all<ComputeNode>('nodes'); }
  node(id: string): ComputeNode { return this.find<ComputeNode>('nodes', id, 'Node'); }
  saveNode(node: ComputeNode, touch = false): ComputeNode {
    this.db.prepare('UPDATE nodes SET data = ?, activity_at = COALESCE(?, activity_at) WHERE id = ?')
      .run(JSON.stringify(node), touch ? this.clock().toISOString() : null, node.id);
    return node;
  }

  nodeActivity(id: string): string {
    return (this.db.prepare('SELECT activity_at FROM nodes WHERE id = ?').get(id) as { activity_at: string }).activity_at;
  }

  private resetQuota(engine: Engine): Engine {
    if (engine.resetAt === null || Date.parse(engine.resetAt) > this.clock().getTime()) return engine;
    return { ...engine, weeklyQuotaPercentUsed: 0, resetAt: null,
      availability: engine.availability === 'quotaLow' ? 'free' : engine.availability };
  }

  private engineState(stored: Engine): Engine {
    const engine = this.resetQuota(stored);
    const chinaPeakActive = engine.id === 'eng_deepseek_flash' && isChinaPeakHours(this.clock());
    let availability: Engine['availability'] = 'free';
    if (engine.availability === 'offline') availability = 'offline';
    else if (engine.busySessionId) availability = 'busy';
    else if (engine.weeklyQuotaPercentUsed >= 90 || engine.availability === 'quotaLow') availability = 'quotaLow';
    else if (chinaPeakActive) availability = 'peakHours';
    return { ...engine, availability, chinaPeakActive };
  }

  engines(): Engine[] { return this.all<Engine>('engines').map((item) => this.engineState(item)); }
  engine(id: string): Engine { return this.engineState(this.find<Engine>('engines', id, 'Engine')); }
  updateEngine(id: string, patch: Partial<Pick<Engine, 'availability' | 'busySessionId' | 'weeklyQuotaPercentUsed' | 'resetAt'>>): Engine {
    const current = this.resetQuota(this.find<Engine>('engines', id, 'Engine'));
    const engine = { ...current, ...patch };
    this.db.prepare('UPDATE engines SET data = ? WHERE id = ?').run(JSON.stringify(engine), engine.id);
    return this.engineState(engine);
  }

  presets(): Preset[] { return this.all<Preset>('presets'); }
  preset(id: string): Preset { return this.find<Preset>('presets', id, 'Preset'); }
  blueprints(): Blueprint[] { return this.all<Blueprint>('blueprints'); }
  blueprint(id: string): Blueprint { return this.find<Blueprint>('blueprints', id, 'Blueprint'); }

  messages(sessionId?: string): Message[] {
    const rows = sessionId === undefined
      ? this.db.prepare('SELECT data FROM messages ORDER BY rowid').all()
      : this.db.prepare('SELECT data FROM messages WHERE session_id = ? ORDER BY rowid').all(sessionId);
    return (rows as DataRow[]).map(decode<Message>);
  }

  message(id: string, sessionId?: string): Message {
    const row = this.db.prepare('SELECT data FROM messages WHERE id = ? AND (? IS NULL OR session_id = ?)')
      .get(id, sessionId ?? null, sessionId ?? null) as DataRow | undefined;
    if (!row) throw new HubError(404, `Message ${id} was not found`);
    return decode<Message>(row);
  }

  saveMessage(message: Message): Message {
    const changes = this.db.prepare(`INSERT INTO messages VALUES (?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET data = excluded.data
      WHERE messages.session_id = excluded.session_id AND messages.parent_id IS excluded.parent_id`)
      .run(message.id, message.sessionId, message.parentId, JSON.stringify(message)).changes;
    if (!changes) throw new HubError(409, 'The message session and parent are immutable');
    return message;
  }

  ancestry(sessionId: string, leafId: string): Message[] {
    this.message(leafId, sessionId);
    const rows = this.db.prepare(`WITH RECURSIVE path(id, parent_id, data, depth) AS (
      SELECT id, parent_id, data, 0 FROM messages WHERE id = ? AND session_id = ?
      UNION ALL SELECT m.id, m.parent_id, m.data, path.depth + 1 FROM messages m JOIN path ON m.id = path.parent_id
    ) SELECT data FROM path ORDER BY depth DESC`).all(leafId, sessionId);
    return (rows as DataRow[]).map(decode<Message>);
  }

  memories(scope?: MemoryFact['scope']): MemoryFact[] {
    const rows = this.db.prepare('SELECT data FROM memories WHERE (? IS NULL OR scope = ?) ORDER BY rowid')
      .all(scope ?? null, scope ?? null);
    return (rows as DataRow[]).map(decode<MemoryFact>);
  }

  memory(id: string): MemoryFact {
    const row = this.db.prepare('SELECT data FROM memories WHERE id = ?').get(id) as DataRow | undefined;
    if (!row) throw new HubError(404, `Memory ${id} was not found`);
    return decode<MemoryFact>(row);
  }

  saveMemory(memory: MemoryFact): MemoryFact {
    if (memory.sourceMessageId) this.message(memory.sourceMessageId);
    this.db.prepare(`INSERT INTO memories VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE
      SET scope = excluded.scope, source_message_id = excluded.source_message_id, data = excluded.data`)
      .run(memory.id, memory.scope, memory.sourceMessageId, JSON.stringify(memory));
    return memory;
  }

  deleteMemory(id: string): void {
    if (!this.db.prepare('DELETE FROM memories WHERE id = ?').run(id).changes) {
      throw new HubError(404, `Memory ${id} was not found`);
    }
  }

  styleProfile(): StyleProfile {
    return decode<StyleProfile>(this.db.prepare('SELECT data FROM style_profile WHERE id = 1').get() as DataRow);
  }

  saveStyleProfile(profile: StyleProfile): StyleProfile {
    this.db.prepare('UPDATE style_profile SET data = ? WHERE id = 1').run(JSON.stringify(profile));
    return profile;
  }

  suggestions(sessionId?: string): Suggestion[] {
    return (this.db.prepare('SELECT data FROM proactive_suggestions WHERE (? IS NULL OR session_id = ?) ORDER BY rowid')
      .all(sessionId ?? null, sessionId ?? null) as DataRow[]).map(decode<Suggestion>);
  }

  suggestion(id: string): Suggestion {
    const row = this.db.prepare('SELECT data FROM proactive_suggestions WHERE id = ?').get(id) as DataRow | undefined;
    if (!row) throw new HubError(404, `Suggestion ${id} was not found`);
    return decode<Suggestion>(row);
  }

  saveSuggestion(suggestion: Suggestion): Suggestion {
    this.db.prepare(`INSERT INTO proactive_suggestions VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data`)
      .run(suggestion.id, suggestion.sessionId, suggestion.actionPresetId, JSON.stringify(suggestion));
    return suggestion;
  }

  saveJob(job: Job): Job {
    this.db.prepare(`INSERT INTO jobs VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET status = excluded.status, data = excluded.data`)
      .run(job.id, job.sessionId, job.status, JSON.stringify(job));
    return job;
  }

  job(id: string): Job {
    const row = this.db.prepare('SELECT data FROM jobs WHERE id = ?').get(id) as DataRow | undefined;
    if (!row) throw new HubError(404, `Job ${id} was not found`);
    return decode<Job>(row);
  }

  openJob(sessionId: string): Job | null {
    const row = this.db.prepare("SELECT data FROM jobs WHERE session_id = ? AND status IN ('queued', 'running', 'paused')")
      .get(sessionId) as DataRow | undefined;
    return row ? decode<Job>(row) : null;
  }

  interruptedJobs(): Job[] {
    return (this.db.prepare("SELECT data FROM jobs WHERE status IN ('queued', 'running')").all() as DataRow[]).map(decode<Job>);
  }

  addApproval(id: string, jobId: string, stepId: string): void {
    if (!this.db.prepare('INSERT OR IGNORE INTO approvals VALUES (?, ?, ?)').run(id, jobId, stepId).changes) {
      throw new HubError(409, 'Tool call ID already exists');
    }
  }

  approval(id: string): { jobId: string; stepId: string } {
    const row = this.db.prepare('SELECT job_id AS jobId, step_id AS stepId FROM approvals WHERE id = ?').get(id);
    if (!row) throw new HubError(404, `Tool call ${id} was not found`);
    return row as { jobId: string; stepId: string };
  }

  addLedgerEntry(entry: LedgerEntry, attempt: number): void {
    this.db.prepare('INSERT OR IGNORE INTO ledger_entries VALUES (?, ?, ?, ?, ?)')
      .run(entry.jobId, entry.stepId, attempt, entry.sessionId, JSON.stringify(entry));
  }

  ledger(sessionId: string) {
    this.session(sessionId);
    const rows = (this.db.prepare('SELECT data FROM ledger_entries WHERE session_id = ? ORDER BY rowid')
      .all(sessionId) as DataRow[]).map(decode<LedgerEntry>);
    const totals = summarizeUsage(rows);
    const participants = new Map<string, Usage[]>();
    for (const row of rows) {
      const group = participants.get(row.participantId) ?? [];
      group.push(row);
      participants.set(row.participantId, group);
    }
    return { sessionId, ...totals, byParticipant: Object.fromEntries(
      [...participants].map(([participantId, entries]) => [participantId, summarizeUsage(entries)]),
    ) };
  }

  appendEvent(event: Omit<HubEvent, 'seq' | 'timestamp'>): HubEvent {
    const timestamp = this.now();
    const row = this.db.prepare(`INSERT INTO events (job_id, seq, session_id, message_id, kind, payload, timestamp)
      VALUES (?, (SELECT COALESCE(MAX(seq), 0) + 1 FROM events WHERE job_id = ?), ?, ?, ?, ?, ?) RETURNING seq`)
      .get(event.jobId, event.jobId, event.sessionId, event.messageId, event.kind, JSON.stringify(event.payload), timestamp) as { seq: number };
    return { ...event, seq: row.seq, timestamp };
  }

  eventPosition(jobId: string, seq: number): number {
    const row = this.db.prepare('SELECT event_id FROM events WHERE job_id = ? AND seq = ?').get(jobId, seq) as { event_id: number } | undefined;
    if (!row) throw new HubError(400, 'Last-Event-ID does not identify a stored event');
    return row.event_id;
  }

  latestEventPosition(): number {
    return (this.db.prepare('SELECT COALESCE(MAX(event_id), 0) AS position FROM events').get() as { position: number }).position;
  }

  *eventsAfter(position: number, sessionId?: string, jobId?: string): Iterable<{ position: number; event: HubEvent }> {
    const rows = this.db.prepare(`SELECT * FROM events WHERE event_id > ? AND (? IS NULL OR session_id = ?)
      AND (? IS NULL OR job_id = ?) ORDER BY event_id`).iterate(position, sessionId ?? null, sessionId ?? null, jobId ?? null, jobId ?? null);
    for (const row of rows as Iterable<EventRow>) {
      yield { position: row.event_id, event: {
        jobId: row.job_id, seq: row.seq, sessionId: row.session_id, messageId: row.message_id,
        kind: row.kind, payload: JSON.parse(row.payload), timestamp: row.timestamp,
      } };
    }
  }
}

function summarizeUsage(entries: Usage[]) {
  const totals = { inputTokens: 0, outputTokens: 0, avgTokensPerSec: 0, mediaRenderSeconds: 0, estimatedCostUsd: 0 };
  let measured = 0;
  for (const entry of entries) {
    totals.inputTokens += entry.inputTokens;
    totals.outputTokens += entry.outputTokens;
    totals.mediaRenderSeconds += entry.mediaRenderSeconds;
    totals.estimatedCostUsd += entry.estimatedCostUsd;
    if (entry.tokensPerSec > 0) {
      totals.avgTokensPerSec += entry.tokensPerSec;
      measured += 1;
    }
  }
  totals.avgTokensPerSec = measured ? totals.avgTokensPerSec / measured : 0;
  return totals;
}
