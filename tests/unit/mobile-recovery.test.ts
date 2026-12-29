import { openDatabase } from '../fixtures/database';
import { expect, it, vi } from 'vitest';
import { feedbackKey, defaultFeedback } from '#lib/application/darts-preferences';
import { MobileRecovery } from '#lib/storage/mobile-recovery';
import { type LocalDatabase, MatchJournal, seedJournal, timestamp } from '../fixtures/journal';

function fixture() {
  let data: string | undefined;
  const values = new Map<string, string>();
  const preferences = {
    getItem: (key: string) => values.get(key) ?? null,
    setItem: (key: string, v: string) => values.set(key, v),
    removeItem: (key: string) => values.delete(key),
  };
  const warn = vi.fn();
  const files = {
    read: vi.fn(async () => data),
    replace: vi.fn(async (value: string) => {
      data = value;
    }),
  };
  return {
    files,
    warn,
    values,
    attach: (db: LocalDatabase) => new MobileRecovery(db, files, preferences, warn),
  };
}

it('restores a lost WebView store from the private copy, retaining journal ownership and projections', async () => {
  const { attach, values, warn } = fixture();
  const before = openDatabase();
  await seedJournal(before);
  await before.readOrCreateDeviceId('first-device');
  await before.saveLanguage('en');
  await before.saveTheme('dark');
  const feedback = JSON.stringify({ ...defaultFeedback, color: 'violet' });
  values.set(feedbackKey, feedback);
  values.set('scoretrackrr.darts-sound', 'false');
  values.set('scoretrackrr.table-mode', 'true');
  await new MatchJournal(before).submit({
    matchId: 'match',
    eventId: 'start',
    commandId: 'start',
    expectedVersion: 0,
    actorPlayerId: 'alice',
    deviceId: 'first-device',
    timestamp,
    action: { type: 'start' },
  });
  await attach(before).initialize();
  values.clear();
  const after = openDatabase();
  await attach(after).initialize();
  for (const table of before.tables) {
    expect(await after.table(table.name).toArray(), table.name).toEqual(await table.toArray());
  }
  expect(await after.readOrCreateDeviceId('second-device')).toBe('first-device');
  expect(values.get(feedbackKey)).toBe(feedback);
  expect(values.get('scoretrackrr.darts-sound')).toBe('false');
  expect(values.has('scoretrackrr.table-mode')).toBe(false);
  expect(warn).not.toHaveBeenCalledWith(true);
});

it('preserves the latest local commit across a restart and does not resurrect deleted profiles', async () => {
  const { attach, files } = fixture();
  const db = openDatabase();
  await db.players.add({
    id: 'removed',
    displayName: 'Removed',
    createdAt: timestamp,
    updatedAt: timestamp,
    color: '#153e35',
  });
  await attach(db).initialize();
  await db.players.delete('removed');
  await db.saveLanguage('en');
  db.close();
  const next = openDatabase(db.name);
  await attach(next).initialize();
  expect(await next.readLanguage()).toBe('en');
  expect(files.read).not.toHaveBeenCalled();
  const restored = openDatabase();
  await attach(restored).initialize();
  expect(await restored.readLanguage()).toBe('en');
  expect(await restored.players.count()).toBe(0);
});

it('mirrors commits from a second connection and retries failed copies without losing the previous one', async () => {
  const { attach, files, warn } = fixture();
  const db = openDatabase();
  const copy = attach(db);
  await copy.initialize();
  const initial = await files.read();
  const stop = copy.listen();
  try {
    const writer = openDatabase(db.name);
    files.replace.mockRejectedValueOnce(new Error('disk full'));
    await writer.saveTheme('dark');
    await copy.flush();
    expect(warn).toHaveBeenLastCalledWith(true);
    expect(await files.read()).toEqual(initial);
    await copy.flush();
    expect(warn).toHaveBeenLastCalledWith(false);
    const restored = openDatabase();
    await attach(restored).initialize();
    expect(await restored.readTheme()).toBe('dark');
  } finally {
    stop();
  }
});

it('never seeds a new database over unreadable recovery data', async () => {
  const { attach, files } = fixture();
  const db = openDatabase();
  files.read.mockRejectedValueOnce(new Error('locked'));
  await expect(attach(db).initialize()).rejects.toThrow('locked');
  files.read.mockResolvedValueOnce(
    '{"version":1,"deviceId":"id","language":"fr","backup":"bad","preferences":{"scoretrackrr.setup-presets.v1":null,"scoretrackrr.darts-sound":null,"scoretrackrr.table-mode":null}}',
  );
  await expect(attach(db).initialize()).rejects.toThrow();
  expect(await db.deviceSettings.count()).toBe(0);
  expect(files.replace).not.toHaveBeenCalled();
});
