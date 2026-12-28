import Dexie from 'dexie';
import {
  isSetupPresets,
  readPresets,
  savePresets,
  type SetupPreset,
} from '#lib/application/setup-presets';
import {
  BackupRepository,
  backupTables,
  encodeBackup,
  parseBackup,
  validateBackup,
  type Backup,
} from './backup';
import type { LocalDatabase } from './database';
import { validateRecord } from './errors';

const limit = 24 * 1024 * 1024;

export interface CloudFile {
  snapshot: string;
  modifiedAt: string;
}

export class EmptyLibrary extends Error {}
export class ActiveMatch extends Error {}
export class LocalChanges extends Error {}
export class PendingDraft extends Error {}

export interface CloudCheckpoint {
  bindingId: string;
  revision: string;
  digest: string;
}

function validCheckpoint(value: Partial<CloudCheckpoint> | null): value is CloudCheckpoint {
  const isHash = (input: unknown) => typeof input === 'string' && /^[a-f0-9]{64}$/.test(input);
  return (
    typeof value?.bindingId === 'string' &&
    !!value.bindingId &&
    isHash(value.digest) &&
    (value.revision === 'missing' || isHash(value.revision))
  );
}

export async function readCheckpoint(db: LocalDatabase, bindingId: string) {
  const saved = await db.deviceSettings.get('cloudCheckpoint');
  if (!saved) return;
  try {
    const value: Partial<CloudCheckpoint> | null = JSON.parse(saved.value);
    if (validCheckpoint(value) && value.bindingId === bindingId) return value;
  } catch {
    // A lost checkpoint requires a new explicit choice of the source.
  }
}

export async function saveCheckpoint(db: LocalDatabase, checkpoint: CloudCheckpoint) {
  validateRecord(validCheckpoint(checkpoint));
  await db.deviceSettings.put({ key: 'cloudCheckpoint', value: JSON.stringify(checkpoint) });
}

// Exclude only the export timestamp. The journal's own timestamps are part of the content.
async function digest(backup: string, exportedAt: string, presets: SetupPreset[]) {
  const input = JSON.stringify([backup.replace(exportedAt, ''), presets]);
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

async function localData(db: LocalDatabase) {
  const data = await new BackupRepository(db).snapshot(new Date().toISOString());
  data.tables.deviceSettings = [];
  return data;
}

async function localDigest(db: LocalDatabase, presets: SetupPreset[]) {
  const data = await localData(db);
  return Dexie.waitFor(digest(encodeBackup(data, true), data.exportedAt, presets));
}

function summary({ tables }: Backup, presets: SetupPreset[], modifiedAt: string) {
  const players = tables.players.filter((row) => !row.deletedAt).length;
  const teams = tables.teams.filter((row) => !row.deletedAt).length;
  const matches = tables.matches.length;
  const favorites = tables.games.filter((row) => row.favorite).length;
  return { modifiedAt, players, teams, matches, favorites, presets: presets.length };
}
export type CloudSummary = ReturnType<typeof summary>;

function empty(copy: CloudSummary) {
  return !(copy.players || copy.teams || copy.matches || copy.favorites || copy.presets);
}

export async function prepareUpload(db: LocalDatabase, linked = false) {
  const data = await localData(db);
  validateBackup(data);
  const presets = readPresets();
  const preview = summary(data, presets, data.exportedAt);
  // Only an initialized device can propagate deletion of its last saved item.
  if (empty(preview) && !linked) throw new EmptyLibrary();
  const backup = encodeBackup(data, true);
  const snapshot = JSON.stringify({
    version: 2,
    backup,
    presets,
    cleared: empty(preview) || undefined,
  });
  validateRecord(new TextEncoder().encode(snapshot).length <= limit);
  return { preview, snapshot, digest: await digest(backup, data.exportedAt, presets) };
}

export function prepareDownload({ snapshot, modifiedAt }: CloudFile) {
  validateRecord(
    typeof modifiedAt === 'string' &&
      Number.isFinite(Date.parse(modifiedAt)) &&
      typeof snapshot === 'string' &&
      snapshot.length <= limit &&
      new TextEncoder().encode(snapshot).length <= limit,
  );
  const saved = JSON.parse(snapshot);
  // A legacy device snapshot is a complete library. Its deletion log only served merging.
  validateRecord((saved?.version === 1 || saved?.version === 2) && isSetupPresets(saved.presets));
  const presets = saved.presets;
  validateRecord(JSON.stringify(presets).length <= 100_000);
  const data = parseBackup(saved.backup);
  validateRecord(data.schemaVersion === 7 && data.formatVersion === 2);
  const projections = validateBackup(data);
  validateRecord(data.tables.deviceSettings.length === 0);
  const preview = summary(data, presets, modifiedAt);
  if (empty(preview) && !(saved.version === 2 && saved.cleared === true)) throw new EmptyLibrary();
  return {
    preview,
    tables: data.tables,
    projections,
    presets,
    digest: () => digest(saved.backup, data.exportedAt, presets),
  };
}

export async function requirePaused(db: LocalDatabase) {
  if (await db.matches.where('status').equals('in_progress').first()) throw new ActiveMatch();
}

export async function replaceLibrary(
  db: LocalDatabase,
  copy: ReturnType<typeof prepareDownload>,
  source: Pick<CloudCheckpoint, 'bindingId' | 'revision'>,
  expected?: CloudCheckpoint,
) {
  const previous = readPresets();
  const drafts = new Map<string, string>();
  let wrotePresets = false;
  try {
    return await db.transaction('rw', db.tables, async () => {
      // Recheck after the download and confirmation, under the write lock.
      await requirePaused(db);
      if (expected) {
        const current = await localDigest(db, previous);
        if (current !== expected.digest) {
          // A write can reach iCloud just before the app closes, before its checkpoint commits.
          if (current !== (await Dexie.waitFor(copy.digest()))) throw new LocalChanges();
          const checkpoint = { ...source, digest: current };
          await saveCheckpoint(db, checkpoint);
          return checkpoint;
        }
      }
      for (const name of backupTables) {
        if (name === 'deviceSettings') continue;
        const table = db.table(name);
        await table.clear();
        await table.bulkAdd(copy.tables[name]);
      }
      await db.matchProjections.clear();
      await db.matchProjections.bulkAdd(copy.projections);
      const checkpoint = { ...source, digest: await localDigest(db, copy.presets) };
      await saveCheckpoint(db, checkpoint);
      if (expected && JSON.stringify(previous) !== JSON.stringify(readPresets()))
        throw new LocalChanges();
      // A different journal can reuse the same match ID and turn number.
      for (let i = localStorage.length - 1; i >= 0; i--) {
        const key = localStorage.key(i);
        if (!key?.startsWith('scoretrackrr.entry.')) continue;
        if (expected) throw new PendingDraft();
        const raw = localStorage.getItem(key);
        if (raw !== null) drafts.set(key, raw);
        localStorage.removeItem(key);
      }
      // A full localStorage must abort the database transaction as well.
      if (JSON.stringify(previous) !== JSON.stringify(copy.presets)) {
        validateRecord(savePresets(copy.presets));
        wrotePresets = true;
      }
      return checkpoint;
    });
  } catch (error) {
    if (wrotePresets) validateRecord(savePresets(previous));
    for (const [key, value] of drafts) localStorage.setItem(key, value);
    throw error;
  }
}
