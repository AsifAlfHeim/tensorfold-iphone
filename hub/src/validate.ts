import { blockKinds, HubError } from './types.ts';
import type { Block } from './types.ts';
import { makeId } from './db.ts';

export type JsonObject = Record<string, unknown>;

export function object(value: unknown, name = 'Body'): JsonObject {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new HubError(400, `${name} must be an object`);
  return value as JsonObject;
}

export function string(value: unknown, name: string, max = 200, allowEmpty = false): string {
  if (typeof value !== 'string' || (!allowEmpty && !value.trim()) || value.length > max) {
    throw new HubError(400, `${name} must be a string of at most ${max} characters`);
  }
  return value;
}

export function identifier(value: unknown, name: string): string {
  const id = string(value, name, 160);
  if (!/^[a-zA-Z0-9_.-]+$/.test(id)) throw new HubError(400, `${name} contains invalid characters`);
  return id;
}

export function nullableId(value: unknown, name: string): string | null {
  return value === null ? null : identifier(value, name);
}

export function boolean(value: unknown, name: string): boolean {
  if (typeof value !== 'boolean') throw new HubError(400, `${name} must be a boolean`);
  return value;
}

export function number(value: unknown, name: string, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < min || value > max) {
    throw new HubError(400, `${name} must be a number between ${min} and ${max}`);
  }
  return value;
}

export function integer(value: unknown, name: string, min: number, max: number): number {
  const parsed = number(value, name, min, max);
  if (!Number.isSafeInteger(parsed)) throw new HubError(400, `${name} must be an integer`);
  return parsed;
}

export function oneOf<T extends string>(value: unknown, name: string, choices: readonly T[]): T {
  if (!choices.includes(value as T)) throw new HubError(400, `${name} must be one of ${choices.join(', ')}`);
  return value as T;
}

export function list<T>(value: unknown, name: string, validate: (item: unknown) => T, max = 32): T[] {
  if (!Array.isArray(value) || value.length > max) throw new HubError(400, `${name} must be an array with at most ${max} items`);
  return value.map(validate);
}

export function ids(value: unknown, name: string): string[] {
  return [...new Set(list(value, name, (item) => identifier(item, name)))];
}

export function block(value: unknown, allowTool = false): Block {
  const input = object(value, 'Block');
  const kind = oneOf(input.kind, 'Block kind', blockKinds);
  if (kind === 'toolCall' && !allowTool) throw new HubError(400, 'Tool calls require the worker approval workflow');
  const result: Block = { id: input.id === undefined ? makeId('blk') : identifier(input.id, 'Block id'), kind };
  for (const field of ['artifactId', 'text', 'mimeType', 'sourceNodeId', 'sourceNodeUrl', 'localCachePath', 'previewUrl', 'hlsUrl'] as const) {
    if (input[field] !== undefined) result[field] = input[field] === null ? null : string(input[field], field, field === 'text' ? 262_144 : 4096, true);
  }
  if (input.progress !== undefined) result.progress = input.progress === null ? null : number(input.progress, 'progress', 0, 1);
  return result;
}
