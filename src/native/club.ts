import type { MatchRecord } from '#lib/domain/records';
import { checkNames } from '#lib/storage/club';
import { validateRecord } from '#lib/storage/errors';
import { find, newId, tables, type Library } from './library';

export function saveGroup(lib: Library, input: { id?: string; name: string; members: string[] }) {
  const groups = lib.data.friendGroups ?? [];
  const { members } = input;
  validateRecord(
    Array.isArray(members) &&
      members.length > 0 &&
      members.length <= 16 &&
      new Set(members).size === members.length &&
      typeof input.name === 'string',
  );
  for (const id of members) {
    const player = find(tables(lib).players, id);
    validateRecord(!player.deletedAt && !player.archivedAt);
  }
  const id = input.id ? find(groups, input.id).id : newId();
  const group = { id, name: input.name.trim(), members };
  const next = input.id ? groups.map((g) => (g.id === id ? group : g)) : [group, ...groups];
  checkNames(next, 128);
  lib.data.friendGroups = next;
  return id;
}
export function removeGroup(lib: Library, id: string) {
  const groups = lib.data.friendGroups ?? [];
  find(groups, id);
  lib.data.friendGroups = groups.filter((g) => g.id !== id);
  if (!lib.data.friendGroups.length) delete lib.data.friendGroups;
}

export function tableRows(lib: Library) {
  if (!lib.data.playTables?.length) return [];
  const matches = new Map(tables(lib).matches.map((m) => [m.id, m]));
  return lib.data.playTables.map((t) => ({
    ...t,
    members: matches.get(t.matchId)!.playersSnapshot.map((p) => p.id),
  }));
}
export function openTable(lib: Library, match: MatchRecord, name: string) {
  validateRecord(typeof name === 'string');
  const next = [...(lib.data.playTables ?? []), { matchId: match.id, name: name.trim() }];
  checkNames(next, 16);
  const seated = new Set(tableRows(lib).flatMap((t) => t.members));
  validateRecord(match.playersSnapshot.every((p) => !seated.has(p.id)));
  lib.data.playTables = next;
}
export function unlinkTable(lib: Library, id: string) {
  if (!lib.data.playTables) return;
  lib.data.playTables = lib.data.playTables.filter((t) => t.matchId !== id);
  if (!lib.data.playTables.length) delete lib.data.playTables;
}
export function parallel(lib: Library, first: string, second: string) {
  const rows = lib.data.playTables;
  return rows?.some((t) => t.matchId === first) && rows.some((t) => t.matchId === second);
}
