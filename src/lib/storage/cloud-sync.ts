import {
  isSetupPresets,
  readPresets,
  savePresets,
  removedPresetsKey,
  readRemovedPresets,
  validRemovedPresets,
  type SetupPreset,
} from '#lib/application/setup-presets';
import { writePreference } from '#lib/application/local-preferences';
import {
  BackupRepository,
  backupTables,
  encodeBackup,
  parseBackup,
  validateBackup,
  type Backup,
  type Row,
} from './backup';
import type { LocalDatabase } from './database';
import { validateRecord } from './errors';

type Tables = Backup['tables'];
const matchTables = [
  'rounds',
  'scoreEvents',
  'matchPermissions',
  'matchAuthorities',
  'peerReplicas',
] as const;

function removedMatches(value: unknown) {
  validateRecord(Array.isArray(value) && value.length <= 50000);
  const removed = new Map<string, number>();
  for (const entry of value) {
    validateRecord(
      Array.isArray(entry) &&
        entry.length === 2 &&
        typeof entry[0] === 'string' &&
        entry[0].length > 0 &&
        entry[0].length <= 128 &&
        Number.isSafeInteger(entry[1]) &&
        entry[1] >= 0,
    );
    removed.set(entry[0], Math.max(removed.get(entry[0]) ?? 0, entry[1]));
  }
  return removed;
}

function readSnapshot(text: string) {
  validateRecord(typeof text === 'string' && text.length <= 24 * 1024 * 1024);
  const saved = JSON.parse(text);
  validateRecord(saved?.version === 1);
  const data = parseBackup(saved.backup);
  validateRecord(data.schemaVersion === 7 && data.formatVersion === 2);
  validateBackup(data);
  validateRecord(isSetupPresets(saved.presets) && validRemovedPresets(saved.removedPresets));
  return {
    tables: data.tables,
    removed: removedMatches(saved.removed),
    presets: saved.presets,
    removedPresets: saved.removedPresets,
  };
}

function byId(rows: Row[]) {
  return new Map(rows.map((row) => [row.id as string, row]));
}
function newer(row: Row, previous: Row) {
  // Deleted profiles must never be revived by an old offline device.
  if (!!row.deletedAt !== !!previous.deletedAt) return !!row.deletedAt;
  const revision = Number(row.revision ?? 0) - Number(previous.revision ?? 0);
  return revision !== 0
    ? revision > 0
    : String(row.updatedAt) > String(previous.updatedAt) ||
        (row.updatedAt === previous.updatedAt && JSON.stringify(row) > JSON.stringify(previous));
}
function events(rows: Row[]) {
  const result = new Map<string, Row[]>();
  for (const row of rows) {
    const id = row.matchId as string;
    const entries = result.get(id) ?? [];
    entries.push(row);
    result.set(id, entries);
  }
  for (const list of result.values()) list.sort((a, b) => Number(a.sequence) - Number(b.sequence));
  return result;
}
function merge(target: Tables, source: Tables, removed: Map<string, number>) {
  let conflict = false;
  for (const table of ['players', 'teams', 'games', 'gameVersions', 'variants'] as const) {
    const current = byId(target[table]);
    const replace = new Set<string>();
    for (const row of source[table]) {
      const id = row.id as string;
      const previous = current.get(id);
      if (!previous) current.set(id, row);
      else if (table === 'games') {
        if (
          String(row.favoriteAt ?? '') > String(previous.favoriteAt ?? '') ||
          (row.favoriteAt === previous.favoriteAt && row.favorite === true && !previous.favorite)
        )
          current.set(id, { ...previous, favorite: row.favorite, favoriteAt: row.favoriteAt });
      } else if ((table === 'players' || table === 'teams') && newer(row, previous))
        current.set(id, row);
      if (table === 'teams' && current.get(id) === row) replace.add(id);
    }
    target[table] = [...current.values()];
    if (replace.size)
      target.teamMemberships = [
        ...target.teamMemberships.filter((row) => !replace.has(row.teamId as string)),
        ...source.teamMemberships.filter((row) => replace.has(row.teamId as string)),
      ];
  }
  const matches = byId(target.matches);
  const localEvents = events(target.scoreEvents);
  const remoteEvents = events(source.scoreEvents);
  const replace = new Set<string>();
  for (const row of source.matches) {
    const id = row.id as string;
    const previous = matches.get(id);
    if (previous) {
      const a = localEvents.get(id) ?? [];
      const b = remoteEvents.get(id) ?? [];
      // Only a prefix of the same journal can be advanced without losing a score.
      if (a.some((event, i) => i < b.length && JSON.stringify(event) !== JSON.stringify(b[i]))) {
        conflict = true;
        continue;
      }
      if (Number(previous.version) >= Number(row.version)) continue;
    }
    matches.set(id, row);
    replace.add(id);
  }
  for (const [id, version] of removed) {
    const current = matches.get(id);
    if (!current) continue;
    if (Number(current.version) > version) {
      conflict = true;
      continue;
    }
    replace.add(id);
    matches.delete(id);
  }
  target.matches = [...matches.values()];
  for (const name of matchTables)
    target[name] = [
      ...target[name].filter((row) => !replace.has(row.matchId as string)),
      ...source[name].filter(
        (row) => replace.has(row.matchId as string) && matches.has(row.matchId as string),
      ),
    ];
  return conflict;
}

function key(table: string, row: Row) {
  if (table === 'matchPermissions') return [row.matchId as string, row.playerId as string];
  return (
    table === 'matchAuthorities' || table === 'matchProjections' ? row.matchId : row.id
  ) as string;
}

async function applyChanges(db: LocalDatabase, name: string, before: Row[], after: Row[]) {
  const previous = new Map(before.map((row) => [JSON.stringify(key(name, row)), row]));
  const changed = after.filter((row) => {
    const id = JSON.stringify(key(name, row));
    const old = previous.get(id);
    previous.delete(id);
    return old !== row && JSON.stringify(old) !== JSON.stringify(row);
  });
  const table = db.table(name);
  if (previous.size) await table.bulkDelete([...previous.values()].map((row) => key(name, row)));
  if (changed.length) await table.bulkPut(changed);
}

// Validate all input before opening the write transaction. Read the local state inside
// it so scores entered during an iCloud download are included in the comparison.
export async function syncCloudData(db: LocalDatabase, snapshots: string[]) {
  const incoming = snapshots.map(readSnapshot);
  const result = await db.transaction('rw', db.tables, async () => {
    const now = new Date().toISOString();
    const data = await new BackupRepository(db).snapshot(now);
    data.tables.deviceSettings = [];
    const before = { ...data.tables };
    const stored = await db.deviceSettings.get('removedMatches');
    const removed = removedMatches(JSON.parse(stored?.value ?? '[]'));
    let conflict = false;
    for (const other of incoming) {
      for (const [id, v] of other.removed) removed.set(id, Math.max(removed.get(id) ?? 0, v));
      if (merge(data.tables, other.tables, removed)) conflict = true;
    }
    const projections = validateBackup(data);
    for (const name of backupTables) {
      if (before[name] !== data.tables[name])
        await applyChanges(db, name, before[name], data.tables[name]);
    }
    if (incoming.length)
      await applyChanges(
        db,
        'matchProjections',
        await db.table('matchProjections').toArray(),
        projections as unknown as Row[],
      );
    const deleted = [...removed].sort(([a], [b]) => a.localeCompare(b));
    if (deleted.length && JSON.stringify(deleted) !== stored?.value)
      await db.deviceSettings.put({ key: 'removedMatches', value: JSON.stringify(deleted) });
    // Keep the wire representation stable across checks when nothing changed.
    for (const table of backupTables)
      data.tables[table].sort((a, b) => {
        const x = JSON.stringify(key(table, a)),
          y = JSON.stringify(key(table, b));
        return x < y ? -1 : x > y ? 1 : 0;
      });
    data.exportedAt = new Date(0).toISOString();
    const current = readPresets();
    const removedLocal = readRemovedPresets();
    const removedPresets = [
      ...new Set([...removedLocal, ...incoming.flatMap((file) => file.removedPresets)]),
    ].sort();
    const active = new Map<string, SetupPreset>();
    for (const preset of [...current, ...incoming.flatMap((file) => file.presets)]) {
      if (!removedPresets.includes(preset.id)) active.set(preset.id, preset);
    }
    const presets = [...active.values()];
    validateRecord(isSetupPresets(presets) && validRemovedPresets(removedPresets));
    const snapshot = JSON.stringify({
      version: 1,
      backup: encodeBackup(data, true),
      removed: deleted,
      presets,
      removedPresets,
    });
    validateRecord(new TextEncoder().encode(snapshot).length <= 24 * 1024 * 1024);
    return { snapshot, conflict, presets, current, removedPresets, removedLocal };
  });
  // Recheck local preferences after IndexedDB commits, before applying a remote edit.
  const { snapshot, conflict, presets, current, removedPresets, removedLocal } = result;
  validateRecord(
    JSON.stringify(current) === JSON.stringify(readPresets()) &&
      JSON.stringify(removedLocal) === JSON.stringify(readRemovedPresets()),
  );
  if (JSON.stringify(removedPresets) !== JSON.stringify(removedLocal))
    validateRecord(writePreference(removedPresetsKey, removedPresets));
  if (JSON.stringify(current) !== JSON.stringify(presets)) validateRecord(savePresets(presets));
  return { snapshot, conflict };
}
