import { priorSetups, type Migration } from './migration';
import { isSetupPresets } from '#lib/application/setup-presets';
import { JournalReplay } from '#lib/domain/journal';
import { gameCatalog } from '#lib/domain/games/catalog';
import { translate } from '#lib/i18n/index';
import { normalizePlayerProfile, type PlayerAvatar } from '#lib/domain/players';
import { activeTeamMembers, normalizeTeamProfile } from '#lib/domain/teams';
import {
  backupTables,
  BackupLimitError,
  withinUtf8Limit,
  encodeBackup,
  restoreBackup,
  type Backup,
  type Row,
} from '#lib/storage/backup';
import { StorageError, validateRecord } from '#lib/storage/errors';
import type {
  GameRecord,
  GameVersionRecord,
  MatchAuthorityRecord,
  MatchRecord,
  MatchProjectionRecord,
  PlayerRecord,
  ScoreEventRecord,
  TeamMembershipRecord,
  TeamRecord,
} from '#lib/domain/records';

export type Tables = {
  games: GameRecord[];
  gameVersions: GameVersionRecord[];
  players: PlayerRecord[];
  teams: TeamRecord[];
  teamMemberships: TeamMembershipRecord[];
  matches: MatchRecord[];
  matchAuthorities: MatchAuthorityRecord[];
  scoreEvents: ScoreEventRecord[];
};

export type Library = {
  data: Backup;
  replay: JournalReplay;
  restored: WeakMap<MatchRecord, MatchProjectionRecord>;
  deviceId: string;
  preferences: Record<string, unknown>;
  language?: string;
  migration?: Migration;
  handoffs: Map<string, { id: string; owner: string }>;
};
export const tables = (library: Library) => library.data.tables as unknown as Tables;

// Practice has a favorite but no match rules. Only persist its row after the first
// toggle so opening an older library does not change its cloud snapshot.
export const dartsPracticeId = 'darts-practice';
export function favoriteRecord(games: GameRecord[], id: string): GameRecord {
  if (id !== dartsPracticeId) return find(games, id);
  return (
    games.find((game) => game.id === id) ?? {
      id,
      slug: id,
      name: translate('games.names.darts-practice', {}, 'fr'),
      state: 'available',
      origin: 'builtin',
    }
  );
}

// Opaque local identifiers, never used for authorization or authentication.
let sequence = 0;
export const newId = () =>
  'n-' +
  Date.now().toString(36) +
  '-' +
  (++sequence).toString(36) +
  '-' +
  Math.random().toString(36).slice(2, 13);

function empty(): Backup {
  const values = Object.fromEntries(
    backupTables.map((name) => [name, []]),
  ) as unknown as Backup['tables'];
  return {
    format: 'scoretrackrr-backup',
    formatVersion: 2,
    schemaVersion: 7,
    exportedAt: new Date().toISOString(),
    tables: values,
  };
}

const MAX_LOCAL_SIZE = 24 * 1024 * 1024;
function unpack(text: string) {
  validateRecord(typeof text === 'string' && withinUtf8Limit(text, MAX_LOCAL_SIZE));
  const wrapped = JSON.parse(text);
  if (wrapped?.format === 'scoretrackrr-backup')
    return { ...restoreBackup(text), envelope: undefined };
  validateRecord([1, 2, 3].includes(wrapped?.version) && typeof wrapped.backup === 'string');
  return { ...restoreBackup(wrapped.backup), envelope: wrapped };
}

export function openLibrary(text?: string): Library {
  return loadLibrary(
    text === undefined ? { data: empty(), envelope: undefined, projections: [] } : unpack(text),
  );
}

function loadLibrary({ data, envelope, projections }: ReturnType<typeof unpack>): Library {
  const library: Library = {
    data,
    replay: new JournalReplay(),
    handoffs: new Map(),
    restored: new WeakMap(),
    deviceId:
      typeof envelope?.deviceId === 'string' && /^[a-zA-Z0-9._:-]{1,128}$/.test(envelope.deviceId)
        ? envelope.deviceId
        : newId(),
    language: typeof envelope?.language === 'string' ? envelope.language : undefined,
    preferences:
      envelope?.preferences && typeof envelope.preferences === 'object' ? envelope.preferences : {},
  };
  if (Array.isArray(envelope?.presets))
    library.preferences['scoretrackrr.setup-presets.v1'] = JSON.stringify(envelope.presets);
  const records = tables(library);
  // The old repository left memberships attached to deleted players.
  // Cache its implicit order without rewriting otherwise unchanged backups.
  if (records.teams.some((team) => !team.memberOrder)) {
    const index = activeTeamMembers(records.teamMemberships);
    for (const team of records.teams) {
      if (!team.memberOrder) legacyOrder.set(team, index.get(team.id)!.sort());
    }
  }
  removeFromTeams(
    library,
    new Set(records.players.filter((p) => p.deletedAt).map((p) => p.id)),
    data.exportedAt,
  );
  // Backup validation already replayed each match. Keep its scores, not a second full journal.
  const byId = new Map(projections.map((projection) => [projection.matchId, projection]));
  for (const match of records.matches) library.restored.set(match, byId.get(match.id)!);
  if (envelope?.version === 1) {
    const theme = data.tables.deviceSettings.find((row) => row.key === 'theme')?.value;
    library.migration = {
      theme: theme === 'dark' || theme === 'light' ? theme : undefined,
      ...priorSetups(library.preferences['scoretrackrr.setup-presets.v1'], records),
    };
  }
  function marker(item: unknown) {
    if (!item || typeof item !== 'object' || !('id' in item) || !('owner' in item)) return;
    const { id, owner } = item;
    if (typeof id === 'string' && typeof owner === 'string')
      library.handoffs.set(id, { id, owner });
  }
  const markers: unknown = envelope?.tableChanges;
  if (Array.isArray(markers) && markers.length <= records.matches.length) markers.forEach(marker);
  marker(envelope?.pendingChange);
  for (const game of gameCatalog) {
    if (!records.games.some((item) => item.id === game.id))
      records.games.push({
        id: game.id,
        slug: game.id,
        name: game.name,
        state: 'available',
        origin: 'builtin',
      });
  }
  return library;
}

export function fork(library: Library): Library {
  const data = library.data;
  const copy = { ...data.tables };
  for (const name of backupTables) copy[name] = data.tables[name].slice();
  return {
    ...library,
    handoffs: new Map(library.handoffs),
    data: { ...data, tables: copy, exportedAt: new Date().toISOString() },
  };
}

export function portable(library: Library, includeSettings = false) {
  const data = library.data;
  // Photo deduplication replaces each image with an index on its working copy.
  return encodeBackup(
    {
      ...data,
      tables: {
        ...data.tables,
        deviceSettings: includeSettings ? data.tables.deviceSettings : [],
        players: data.tables.players.map((p) => ({ ...p })),
        matches: data.tables.matches.map((m) => ({
          ...m,
          playersSnapshot: (m.playersSnapshot as Row[]).map((p) => ({ ...p })),
        })),
      },
    },
    true,
  );
}
export function pendingFor(lib: Library, id: string) {
  return lib.handoffs.get(id);
}

export function localFile(library: Library) {
  // Keep the v3 envelope. Extra paused matches share the list originally used for tables.
  const markers = [...library.handoffs.values()];
  const pendingChange = markers.find(
    ({ id }) => !library.data.playTables?.some((t) => t.matchId === id),
  );
  const tableChanges = markers.filter((marker) => marker !== pendingChange);
  const state = JSON.stringify({
    version: 3,
    deviceId: library.deviceId,
    language: library.language,
    preferences: library.preferences,
    pendingChange,
    tableChanges: tableChanges.length ? tableChanges : undefined,
    backup: portable(library, true),
  });
  if (!withinUtf8Limit(state, MAX_LOCAL_SIZE)) throw new BackupLimitError();
  return state;
}

export function readCloudLibrary(text: string): Library {
  validateRecord(typeof text === 'string' && text.length > 0);
  const incoming = unpack(text);
  const { envelope, data } = incoming;
  validateRecord(data.tables.deviceSettings.length === 0);
  if (envelope) {
    // Only 0.2 cloud copies used wrappers. A local recovery file is never a cloud snapshot.
    validateRecord(
      (envelope.version === 1 || envelope.version === 2) &&
        isSetupPresets(envelope.presets) &&
        JSON.stringify(envelope.presets).length <= 100_000,
    );
    const { players, teams, games, matches } = data.tables;
    const populated =
      players.some((player) => !player.deletedAt && !player.archivedAt) ||
      teams.some((team) => !team.deletedAt && !team.archivedAt) ||
      matches.length > 0 ||
      games.some((game) => game.favorite);
    // Older cloud clients explicitly marked deletion of the last item. Presets alone
    // cannot replace a library because setup preferences stay on the receiving device.
    validateRecord(
      populated
        ? envelope.cleared === undefined || envelope.cleared === false
        : envelope.version === 2 && envelope.cleared === true && !envelope.presets.length,
    );
  }
  return loadLibrary({ ...incoming, envelope: undefined });
}

export function replaceFromCloud(lib: Library, text: string): Library {
  validateRecord(!tables(lib).matches.some((m) => m.status === 'in_progress'));
  const other = readCloudLibrary(text);
  other.data.tables.deviceSettings = lib.data.tables.deviceSettings;
  return {
    ...lib,
    data: other.data,
    restored: other.restored,
    replay: other.replay,
  };
}

export function find<T extends { id: string }>(rows: readonly T[], id: string): T {
  const result = rows.find((item) => item.id === id);
  if (!result) throw new StorageError('missing_reference');
  return result;
}
export function save<T extends { id: string }>(rows: T[], row: T) {
  const index = rows.findIndex((item) => item.id === row.id);
  if (index >= 0) rows[index] = row;
  else rows.push(row);
}

function nextRevision(row?: PlayerRecord | TeamRecord) {
  const revision = (row?.revision ?? 0) + 1;
  validateRecord(Number.isSafeInteger(revision));
  return revision;
}

// Compare normalized profile fields only, excluding revisions and sync timestamps.
function sameProfile<T extends object>(left: T, right: T) {
  return (Object.keys(left) as (keyof T)[]).every((key) => left[key] === right[key]);
}

// Quick creation has no color picker. Use the same vivid hue range as the native forms.
function randomProfileColor() {
  const hue = Math.random() * 6;
  const channel = (offset: number) => {
    const k = (hue + offset) % 6;
    return Math.round(255 * 0.86 * (1 - 0.78 * Math.max(0, Math.min(1, k, 4 - k))))
      .toString(16)
      .padStart(2, '0');
  };
  return '#' + channel(5) + channel(3) + channel(1);
}

export function savePlayer(
  lib: Library,
  input: {
    id?: string;
    name: string;
    email?: string;
    photo?: string;
    avatar?: PlayerAvatar;
    color?: string;
  },
  at: string,
) {
  const { players } = tables(lib);
  const old = input.id ? find(players, input.id) : undefined;
  validateRecord(!old?.deletedAt);
  const email = input.email ?? old?.email;
  const changedAddress = email?.trim().toLowerCase() !== old?.email;
  const keepAvatar = input.photo === undefined && !(old?.avatar === 'gravatar' && changedAddress);
  const avatar = input.avatar ?? (keepAvatar ? old?.avatar : input.photo ? 'photo' : 'initials');
  const profile = normalizePlayerProfile({
    displayName: input.name,
    email,
    avatar,
    avatarImage: keepAvatar ? old?.avatarImage : input.photo || undefined,
    color: input.color ?? old?.color ?? randomProfileColor(),
  });
  if (old && sameProfile(profile, normalizePlayerProfile(old)))
    return { savedId: old.id, changed: false };
  const id = old?.id ?? newId();
  save(players, {
    ...profile,
    id,
    createdAt: old?.createdAt ?? at,
    updatedAt: at,
    revision: nextRevision(old),
  });
  return { savedId: id, changed: true };
}
const legacyOrder = new WeakMap<TeamRecord, string[]>();
export function teamMembers(team: TeamRecord) {
  const order = team.memberOrder ?? legacyOrder.get(team);
  validateRecord(!!order);
  return order;
}
export function saveTeam(
  lib: Library,
  input: { id?: string; name: string; color?: string; members: string[] },
  at: string,
) {
  const t = tables(lib);
  const old = input.id ? find(t.teams, input.id) : undefined;
  validateRecord(!old?.deletedAt && Array.isArray(input.members));
  const id = old?.id ?? newId();
  for (const member of input.members) validateRecord(!find(t.players, member).deletedAt);
  const team = normalizeTeamProfile(
    {
      name: input.name,
      avatar: old?.avatar,
      format: input.members.length === 2 ? old?.format : 'free',
      color: input.color ?? old?.color ?? randomProfileColor(),
    },
    input.members,
  );
  if (old) {
    const previous = teamMembers(old);
    if (
      input.members.length === previous.length &&
      input.members.every((member, i) => member === previous[i]) &&
      sameProfile(team, normalizeTeamProfile(old, previous))
    )
      return { savedId: id, changed: false };
  }
  save(t.teams, {
    ...team,
    id,
    memberOrder: input.members,
    createdAt: old?.createdAt ?? at,
    updatedAt: at,
    revision: nextRevision(old),
  });
  // A reorder only changes memberOrder. Keep the original membership IDs and dates.
  const added = new Set(input.members);
  t.teamMemberships = t.teamMemberships.filter((row) => {
    if (row.teamId !== id || row.leftAt) return true;
    return added.delete(row.playerId);
  });
  for (const playerId of added)
    t.teamMemberships.push({ id: newId(), teamId: id, playerId, joinedAt: at });
  return { savedId: id, changed: true };
}

function deleted<T extends TeamRecord | PlayerRecord>(row: T, at: string) {
  return { ...row, deletedAt: at, updatedAt: at, revision: nextRevision(row) };
}

export function deleteTeam(lib: Library, id: string, at: string) {
  const { teams } = tables(lib);
  const team = find(teams, id);
  if (team.deletedAt) return false;
  save(teams, deleted(team, at));
  return true;
}

export function deletePlayers(lib: Library, ids: string[], at: string) {
  validateRecord(Array.isArray(ids) && ids.length > 0);
  const removed = new Set(ids);
  validateRecord(removed.size === ids.length);
  const t = tables(lib);
  let found = 0;
  let changed = false;
  t.players = t.players.map((player) => {
    if (!removed.has(player.id)) return player;
    found++;
    if (player.deletedAt) return player;
    changed = true;
    return { ...deleted(player, at), email: undefined, avatar: 'initials', avatarImage: undefined };
  });
  validateRecord(found === removed.size);
  if (changed) {
    removeFromTeams(lib, removed, at);
    if (lib.data.friendGroups) {
      lib.data.friendGroups = lib.data.friendGroups
        .map((g) => ({ ...g, members: g.members.filter((id) => !removed.has(id)) }))
        .filter((g) => g.members.length);
      if (!lib.data.friendGroups.length) delete lib.data.friendGroups;
    }
  }
  return changed;
}

// Apply one roster edit per team. Historical lineups belong to their matches.
function removeFromTeams(lib: Library, removed: Set<string>, at: string) {
  if (!removed.size) return;
  const t = tables(lib);
  const changed = new Set<string>();
  t.teams = t.teams.map((team) => {
    if (team.deletedAt) return team;
    const before = teamMembers(team);
    const members = before.filter((id) => !removed.has(id));
    if (members.length === before.length) return team;
    if (!members.length) return deleted(team, at);
    changed.add(team.id);
    return {
      ...team,
      memberOrder: members,
      format: 'free',
      updatedAt: at,
      revision: nextRevision(team),
    };
  });
  if (changed.size)
    t.teamMemberships = t.teamMemberships.filter(
      (row) => row.leftAt || !changed.has(row.teamId) || !removed.has(row.playerId),
    );
}
