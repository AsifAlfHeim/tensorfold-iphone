import type { HubRepository } from './db.ts';
import type { EventKind, HubEvent, Message, Session } from './types.ts';

export class EventBus {
  private readonly repository: HubRepository;
  private readonly listeners = new Set<(event: HubEvent) => void>();

  constructor(repository: HubRepository) { this.repository = repository; }

  subscribe(listener: (event: HubEvent) => void): () => void {
    this.listeners.add(listener);
    return () => { this.listeners.delete(listener); };
  }

  emit(jobId: string, sessionId: string | null, messageId: string | null, kind: EventKind, payload: unknown): HubEvent {
    const event = this.repository.appendEvent({ jobId, sessionId, messageId, kind, payload });
    this.repository.afterCommit(() => {
      for (const listener of this.listeners) {
        try { listener(event); } catch { this.listeners.delete(listener); }
      }
    });
    return event;
  }

  sessionUpdated(session: Session, message?: Message): void {
    this.emit(`system_${session.id}`, session.id, session.activeLeafMessageId, 'sessionUpdated', { session, message });
  }
}
