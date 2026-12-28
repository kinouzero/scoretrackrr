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

function summary({ tables }: Backup, presets: SetupPreset[], modifiedAt: string) {
  const players = tables.players.filter((row) => !row.deletedAt).length;
  const teams = tables.teams.filter((row) => !row.deletedAt).length;
  const matches = tables.matches.length;
  const favorites = tables.games.filter((row) => row.favorite).length;
  if (!players && !teams && !matches && !favorites && !presets.length) throw new EmptyLibrary();
  return { modifiedAt, players, teams, matches, favorites, presets: presets.length };
}
export type CloudSummary = ReturnType<typeof summary>;

export async function prepareUpload(db: LocalDatabase) {
  const now = new Date().toISOString();
  const data = await new BackupRepository(db).snapshot(now);
  data.tables.deviceSettings = [];
  validateBackup(data);
  const presets = readPresets();
  const preview = summary(data, presets, now);
  const snapshot = JSON.stringify({ version: 2, backup: encodeBackup(data, true), presets });
  validateRecord(new TextEncoder().encode(snapshot).length <= limit);
  return { preview, snapshot };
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
  return { preview: summary(data, presets, modifiedAt), tables: data.tables, projections, presets };
}

export async function requirePaused(db: LocalDatabase) {
  if (await db.matches.where('status').equals('in_progress').first()) throw new ActiveMatch();
}

export async function replaceLibrary(db: LocalDatabase, copy: ReturnType<typeof prepareDownload>) {
  const previous = readPresets();
  const drafts = new Map<string, string>();
  let wrotePresets = false;
  try {
    await db.transaction('rw', db.tables, async () => {
      // Recheck after the download and confirmation, under the write lock.
      await requirePaused(db);
      for (const name of backupTables) {
        if (name === 'deviceSettings') continue;
        const table = db.table(name);
        await table.clear();
        await table.bulkAdd(copy.tables[name]);
      }
      await db.matchProjections.clear();
      await db.matchProjections.bulkAdd(copy.projections);
      // A different journal can reuse the same match ID and turn number.
      for (let i = localStorage.length - 1; i >= 0; i--) {
        const key = localStorage.key(i);
        if (!key?.startsWith('scoretrackrr.entry.')) continue;
        const raw = localStorage.getItem(key);
        if (raw !== null) drafts.set(key, raw);
        localStorage.removeItem(key);
      }
      // A full localStorage must abort the database transaction as well.
      if (JSON.stringify(previous) !== JSON.stringify(copy.presets)) {
        validateRecord(savePresets(copy.presets));
        wrotePresets = true;
      }
    });
  } catch (error) {
    if (wrotePresets) validateRecord(savePresets(previous));
    for (const [key, value] of drafts) localStorage.setItem(key, value);
    throw error;
  }
}
