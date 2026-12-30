import type { JsonObject, JsonValue } from '#lib/domain/records';
import { validateRecord } from '#lib/storage/errors';
import { rosterConflict, validateRosterChange } from './competitions';
import {
  deletePlayers,
  find,
  localFile,
  openLibrary,
  saveTeam,
  tables,
  teamMembers,
  type Library,
} from './library';

export class MergeConflict extends Error {}

// Only rewrite typed references. Names, device identifiers, event IDs and game-specific
// values can contain exactly the same text as a player ID.
function rewrite(value: JsonObject, source: string, keep: string, individual: boolean): JsonObject {
  const keys = new Set(
    individual
      ? [
          'playerId',
          'ownerId',
          'firstThrowOwnerId',
          'firstStarterId',
          'dartsCorkWinnerId',
          'ownerIds',
        ]
      : ['playerId'],
  );
  const walk = (item: JsonValue, key: string): JsonValue => {
    if (item === source && keys.has(key)) return keep;
    if (Array.isArray(item)) return item.map((v) => walk(v, key));
    if (item && typeof item === 'object')
      return Object.fromEntries(Object.entries(item).map(([field, v]) => [field, walk(v, field)]));
    return item;
  };
  return walk(value, '') as JsonObject;
}

function planMerge(lib: Library, keep: string, source: string) {
  const t = tables(lib);
  validateRecord(
    keep !== source &&
      [keep, source].every((id) => {
        const row = find(t.players, id);
        return !row.deletedAt && !row.archivedAt;
      }),
  );
  const affected = t.matches.filter((m) => m.playersSnapshot.some((p) => p.id === source));
  const replace = (id: string) => (id === source ? keep : id);
  const roster = (ids: readonly string[]) => [...new Set(ids.map(replace))];
  const teams = new Map<string, string[]>();
  for (const team of t.teams) {
    const members = teamMembers(team);
    if (!team.deletedAt && members.includes(source)) teams.set(team.id, roster(members));
  }
  const competition = (
    lib.data.competitions?.find(
      (e) =>
        !e.teams && e.members.some((p) => p.id === source) && e.members.some((p) => p.id === keep),
    ) ?? rosterConflict(lib, teams)
  )?.name;
  const conflict =
    !!competition || affected.some((m) => m.playersSnapshot.some((p) => p.id === keep));
  const busy = affected.some(
    (m) =>
      m.status === 'in_progress' || lib.data.playTables?.some((table) => table.matchId === m.id),
  );
  const preview = { matches: affected.length, teams: teams.size, conflict, busy, competition };
  return { preview, teams, replace, roster };
}

export function previewMerge(lib: Library, keep: string, source: string) {
  return planMerge(lib, keep, source).preview;
}

// The caller always provides a fork. Replay the edited journals before committing any changes.
export function mergePlayers(lib: Library, keep: string, source: string) {
  const { preview, teams, replace, roster } = planMerge(lib, keep, source);
  if (preview.conflict || preview.busy) throw new MergeConflict();
  const t = tables(lib);
  const at = lib.data.exportedAt;
  const target = find(t.players, keep);
  for (const team of t.teams) {
    const members = teams.get(team.id);
    if (members) saveTeam(lib, { id: team.id, name: team.name, members }, at);
  }
  if (lib.data.friendGroups)
    lib.data.friendGroups = lib.data.friendGroups.map((g) => ({
      ...g,
      members: roster(g.members),
    }));
  if (lib.data.competitions)
    lib.data.competitions = lib.data.competitions.map((event) => {
      if (event.teams || !event.members.some((p) => p.id === source)) return event;
      return {
        ...event,
        members: event.members.map((p) =>
          p.id === source ? { id: keep, name: target.displayName } : p,
        ),
        ...(event.active ? { active: event.active.map(replace) } : {}),
      };
    });
  const changed = new Map<string, boolean>();
  t.matches = t.matches.map((m) => {
    if (!m.playersSnapshot.some((p) => p.id === source)) return m;
    const solo = m.mode === 'individual';
    changed.set(m.id, solo);
    return {
      ...m,
      organizerPlayerId: replace(m.organizerPlayerId),
      settingsSnapshot: rewrite(m.settingsSnapshot, source, keep, solo),
      playersSnapshot: m.playersSnapshot.map((p) =>
        p.id === source ? { ...p, id: keep, displayName: target.displayName } : p,
      ),
      teamsSnapshot: m.teamsSnapshot.map((team) => ({
        ...team,
        playerIds: team.playerIds.map(replace),
      })),
    };
  });
  t.scoreEvents = t.scoreEvents.map((e) =>
    changed.has(e.matchId)
      ? {
          ...e,
          actorPlayerId: replace(e.actorPlayerId),
          payload: rewrite(e.payload, source, keep, changed.get(e.matchId)!),
        }
      : e,
  );
  for (const key of ['matchAuthorities', 'matchPermissions'] as const) {
    lib.data.tables[key] = lib.data.tables[key].map((row) => {
      const copy = { ...row };
      for (const field of ['playerId', 'targetPlayerId', 'grantedBy'])
        if (copy[field] === source) copy[field] = keep;
      return copy;
    });
  }
  for (const [id, { owner }] of lib.handoffs) {
    if (changed.get(id)) lib.handoffs.set(id, { id, owner: replace(owner) });
  }
  deletePlayers(lib, [source], at);
  // A smaller team can invalidate an open ballot even when other games remain playable.
  validateRosterChange(lib);
  return openLibrary(localFile(lib));
}
