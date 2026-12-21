import { makeId } from './db.ts';
import type { HubRepository } from './db.ts';
import type { EventBus } from './events.ts';
import type { LeaseManager } from './leases.ts';
import { HubError, modes, roles, statuses } from './types.ts';
import type { CompanionRole, Session } from './types.ts';
import { boolean, identifier, ids, nullableId, object, oneOf, string } from './validate.ts';
import type { JsonObject } from './validate.ts';

export class Sessions {
  private readonly repository: HubRepository;
  private readonly events: EventBus;
  private readonly leases: LeaseManager;

  constructor(repository: HubRepository, events: EventBus, leases: LeaseManager) {
    this.repository = repository;
    this.events = events;
    this.leases = leases;
  }

  private validateSelection(session: Session): void {
    const preset = this.repository.preset(session.presetId);
    if ((session.localOnly || preset.requiresLocalOnlySafe) && session.selectedEngineIds.length) {
      throw new HubError(403, 'This session or preset requires local compute');
    }
    for (const id of session.selectedNodeIds) this.repository.node(id);
    for (const id of session.selectedEngineIds) this.repository.engine(id);
  }

  private attributes(session: Session, input: JsonObject): Session {
    const next = { ...session, updatedAt: this.repository.now() };
    if (input.title !== undefined) next.title = string(input.title, 'title');
    if (input.mode !== undefined) next.mode = oneOf(input.mode, 'mode', modes);
    if (input.localOnly !== undefined) next.localOnly = boolean(input.localOnly, 'localOnly');
    if (input.presetId !== undefined) next.presetId = identifier(input.presetId, 'presetId');
    if (input.selectedNodeIds !== undefined) next.selectedNodeIds = ids(input.selectedNodeIds, 'selectedNodeIds');
    if (input.selectedEngineIds !== undefined) next.selectedEngineIds = ids(input.selectedEngineIds, 'selectedEngineIds');
    if (input.companionRoles !== undefined) {
      const entries = Object.entries(object(input.companionRoles, 'companionRoles'));
      if (entries.length > 64) throw new HubError(400, 'Too many companion devices');
      next.companionRoles = Object.fromEntries(entries.map(([deviceId, role]) =>
        [identifier(deviceId, 'deviceId'), oneOf(role, 'role', roles)]));
    }
    if (next.blueprintId && this.repository.blueprint(next.blueprintId).localOnly && !next.localOnly) {
      throw new HubError(403, 'This blueprint requires Local-Only mode');
    }
    return next;
  }

  create(input: JsonObject): Session {
    return this.repository.transaction(() => {
      const blueprint = input.blueprintId == null ? null : this.repository.blueprint(identifier(input.blueprintId, 'blueprintId'));
      const now = this.repository.now();
      const session = this.attributes({
        id: makeId('sess'), title: blueprint?.name ?? 'New Session', status: 'idle',
        mode: blueprint?.mode ?? 'orchestrated', localOnly: blueprint?.localOnly ?? false,
        presetId: blueprint?.presetId ?? 'preset_daily_brain', blueprintId: blueprint?.id ?? null,
        activeLeafMessageId: null, selectedNodeIds: blueprint?.selectedNodeIds ?? [],
        selectedEngineIds: blueprint?.selectedEngineIds ?? [], companionRoles: {}, createdAt: now, updatedAt: now,
      }, input);
      if (input.status !== undefined) session.status = oneOf(input.status, 'status', statuses);
      if (input.activeLeafMessageId != null) throw new HubError(400, 'A new session has no messages');
      if (input.mode === undefined && this.repository.preset(session.presetId).executionKind === 'race') session.mode = 'race';
      this.validateSelection(session);
      this.repository.saveSession(session);
      this.events.sessionUpdated(session);
      return session;
    });
  }

  patch(id: string, input: JsonObject): Session {
    return this.repository.transaction(() => {
      const current = this.repository.session(id);
      if (input.blueprintId !== undefined && input.blueprintId !== current.blueprintId) throw new HubError(409, 'A session blueprint is fixed at creation');
      const session = this.attributes(current, input);
      if (input.activeLeafMessageId !== undefined) {
        session.activeLeafMessageId = nullableId(input.activeLeafMessageId, 'activeLeafMessageId');
        if (session.activeLeafMessageId) this.repository.message(session.activeLeafMessageId, id);
      }
      if (input.presetId !== undefined && input.mode === undefined) {
        session.mode = this.repository.preset(session.presetId).executionKind === 'race' ? 'race' : 'orchestrated';
      }
      if (input.status !== undefined) session.status = oneOf(input.status, 'status', statuses);
      this.validateSelection(session);
      const job = this.repository.openJob(id);
      const routingChanged = current.localOnly !== session.localOnly || current.mode !== session.mode || current.presetId !== session.presetId ||
        input.selectedNodeIds !== undefined || input.selectedEngineIds !== undefined;
      if (job && (routingChanged || session.activeLeafMessageId !== current.activeLeafMessageId ||
        !['active', 'paused'].includes(session.status))) throw new HubError(409, 'Finish the open turn before changing its route, branch, or status');
      if (session.status !== 'paused' && current.status === 'paused') {
        throw new HubError(409, 'Use the resume endpoint to reactivate a paused session');
      }
      if (session.status === 'paused' && current.status !== 'paused') {
        this.leases.pause(id, 'soft');
      } else if (routingChanged || session.status === 'archived' || session.status === 'idle') {
        this.leases.release(id);
      }
      this.repository.saveSession(session);
      this.events.sessionUpdated(session);
      return session;
    });
  }

  companion(id: string, deviceId: string, role: CompanionRole): Session {
    const session = this.repository.session(id);
    return this.patch(id, { companionRoles: { ...session.companionRoles, [deviceId]: role } });
  }
}
