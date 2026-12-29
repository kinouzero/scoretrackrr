import { openDatabase } from '../fixtures/database';
import { describe, expect, it, vi } from 'vitest';
import {
  BackupRepository,
  encodeBackup,
  exportHistoryCsv,
  validateBackup,
} from '#lib/storage/backup';
import { CatalogRepository } from '#lib/storage/catalog';
import { storageOperation } from '#lib/storage/errors';
import { MobileRecovery } from '#lib/storage/mobile-recovery';
import { MatchJournal, seedJournal, timestamp } from '../fixtures/journal';

describe('recovery of local data', () => {
  it('restores favorite flags over a freshly seeded catalog without overwriting an explicit choice', async () => {
    const db = openDatabase();
    const catalog = new CatalogRepository(db);
    await catalog.initialize(timestamp);
    await catalog.setFavorite('petanque', true);
    const data = await new BackupRepository(db).export(timestamp);
    const other = openDatabase();
    const destination = new CatalogRepository(other);
    await destination.initialize(timestamp);
    const backup = new BackupRepository(other);
    await backup.restore(data);
    expect((await destination.list({ favorites: true })).items.map((item) => item.id)).toEqual([
      'petanque',
    ]);
    await destination.setFavorite('petanque', false);
    await expect(backup.restore(data)).rejects.toThrow('conflict');
    expect((await other.games.get('petanque'))?.favorite).toBe(false);
  });
  it('includes former members in history but requires a current roster', async () => {
    const db = openDatabase();
    await seedJournal(db);
    const data = await new BackupRepository(db).snapshot(timestamp);
    const rows = data.tables.teamMemberships;
    rows.push({
      id: 'former',
      teamId: 'blue',
      playerId: 'emma',
      joinedAt: timestamp,
      leftAt: timestamp,
    });
    expect(validateBackup(data)).toHaveLength(1);
    for (const row of rows) if (row.teamId === 'blue') row.leftAt = timestamp;
    expect(() => validateBackup(data)).toThrow('INVALID_TEAM_members');
  });
  it('checks round ownership, sequence, status and prepared receiving device before restore', async () => {
    const db = openDatabase();
    await seedJournal(db);
    const data = await new BackupRepository(db).snapshot(timestamp);
    const round = { id: 'round', matchId: 'match', sequence: 1, status: 'open' };
    const offer = {
      matchId: 'match',
      deviceId: 'a',
      epoch: 0,
      state: 'prepared',
      playerId: 'alice',
      transferId: 'offer',
      targetPlayerId: 'emma',
      targetSessionId: 'channel',
      baseVersion: 0,
      targetDeviceId: 'b',
    };
    data.tables.rounds.push(round);
    data.tables.matchAuthorities.push(offer);
    expect(validateBackup(data)).toHaveLength(1);
    for (const patch of [
      { matchId: 'absent' },
      { sequence: 1.5 },
      { sequence: 0 },
      { status: 'invalid' },
    ]) {
      data.tables.rounds[0] = { ...round, ...patch };
      expect(() => validateBackup(data)).toThrow('invalid_record');
    }
    data.tables.rounds[0] = round;
    data.tables.matchAuthorities[0] = { ...offer, targetDeviceId: 'a' };
    expect(() => validateBackup(data)).toThrow('invalid_record');
  });
  it('bounds expanded photo memory even when a single image is reused across snapshots', async () => {
    const data = await new BackupRepository(openDatabase()).snapshot(timestamp);
    const avatarImage = 'data:image/png;base64,' + 'A'.repeat(179960);
    data.tables.matches = Array.from({ length: 750 }, () => ({
      playersSnapshot: [{ avatarImage }],
    }));
    expect(() => encodeBackup(data, true)).toThrow(
      expect.objectContaining({ message: 'backup_limit', canOmitPhotos: true }),
    );
  });
  it('stops a snapshot when a table reaches the first row above the limit', async () => {
    const db = openDatabase();
    await db.open();
    // Model the capped IndexedDB read without writing 50,001 records in every test run.
    const read = vi
      .spyOn(db.Collection.prototype, 'toArray')
      .mockResolvedValueOnce(Array(50001).fill({ key: 'theme', value: 'dark' }));
    try {
      await expect(new BackupRepository(db).snapshot(timestamp)).rejects.toMatchObject({
        message: 'backup_limit',
        canOmitPhotos: false,
      });
    } finally {
      read.mockRestore();
    }
  });
  it('exports an empty winner column for older projections without winnerIds', async () => {
    const db = openDatabase();
    await seedJournal(db);
    const value = await new MatchJournal(db).inspect('match');
    const inspect = vi.spyOn(MatchJournal.prototype, 'inspect').mockResolvedValueOnce({
      ...value,
      journal: {
        ...value.journal,
        projection: { ...value.journal.projection, winnerIds: undefined },
      },
    });
    try {
      expect(await exportHistoryCsv(db)).toContain('"draft","",');
    } finally {
      inspect.mockRestore();
    }
  });
  it('joins a pending recovery write and copies changes scheduled during it', async () => {
    const db = openDatabase();
    await db.readOrCreateDeviceId('source');
    let started!: () => void, release!: () => void;
    const beginning = new Promise<void>((resolve) => {
      started = resolve;
    });
    const gate = new Promise<void>((resolve) => {
      release = resolve;
    });
    const replace = vi
      .fn<(data: string) => Promise<void>>()
      .mockResolvedValue(undefined)
      .mockImplementationOnce(async () => {
        started();
        await gate;
      });
    const copy = new MobileRecovery(
      db,
      { read: async () => undefined, replace },
      { getItem: () => null, setItem: vi.fn(), removeItem: vi.fn() },
      vi.fn(),
    );
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    try {
      copy.schedule();
      copy.schedule();
      vi.advanceTimersByTime(750);
      await beginning;
      await db.saveLanguage('en');
      copy.schedule();
      const joined = copy.flush();
      expect(copy.flush()).toBe(joined);
      release();
      await joined;
      expect(replace).toHaveBeenCalledTimes(2);
      expect(JSON.parse(replace.mock.calls[1]![0]).language).toBe('en');
    } finally {
      release();
      vi.useRealTimers();
    }
  });
  it('rejects invalid local device IDs without storing them', async () => {
    const db = openDatabase();
    await expect(db.readOrCreateDeviceId('not valid')).rejects.toThrow('Invalid device ID');
    expect(await db.readOrCreateDeviceId('valid')).toBe('valid');
  });
  it('retains the underlying error for IndexedDB constraints and nonstandard failures', async () => {
    for (const [cause, code] of [
      [new DOMException('duplicate', 'ConstraintError'), 'conflict'],
      ['offline', 'unavailable'],
    ] as const) {
      await expect(storageOperation(() => Promise.reject(cause))).rejects.toMatchObject({
        cause,
        code,
      });
    }
  });
});
