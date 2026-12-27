import 'fake-indexeddb/auto';
import { afterEach, expect, it, vi } from 'vitest';
import { get } from 'svelte/store';
import { CloudSync } from '#lib/application/icloud';
import { syncCloudData } from '#lib/storage/cloud-sync';
import { BackupRepository } from '#lib/storage/backup';
import { CatalogRepository } from '#lib/storage/catalog';
import { LocalRepository } from '#lib/storage/repository';
import { LocalDatabase, MatchJournal, seedJournal, timestamp } from '../fixtures/journal';

const opened: LocalDatabase[] = [];
function database() {
  const db = new LocalDatabase(crypto.randomUUID());
  opened.push(db);
  return db;
}
afterEach(async () => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
  for (const db of opened.splice(0)) await db.delete();
});
async function send(db: LocalDatabase, deviceId: string, version = 0) {
  await new MatchJournal(db).submit({
    matchId: 'match',
    eventId: deviceId + version,
    commandId: deviceId + version,
    expectedVersion: version,
    actorPlayerId: 'alice',
    deviceId,
    timestamp,
    action: { type: version ? 'pause' : 'start' },
  });
}
const localPhoto = 'data:image/jpeg;base64,/9j/AA==';
it('syncs two independent libraries, photos, teams, favorites and score history without sharing device settings', async () => {
  const phone = database(),
    pad = database();
  await seedJournal(phone);
  await phone.readOrCreateDeviceId('phone');
  await phone.saveTheme('dark');
  await pad.readOrCreateDeviceId('pad');
  await pad.saveLanguage('en');
  await new CatalogRepository(phone).initialize(timestamp);
  await new CatalogRepository(pad).initialize('2026-12-01T10:00:00.000Z');
  await new CatalogRepository(phone).setFavorite('petanque', true);
  await new LocalRepository(pad).createPlayer({
    id: 'extra',
    displayName: 'Alex',
    avatar: 'photo',
    avatarImage: localPhoto,
    isGuest: false,
    color: '#123456',
    createdAt: timestamp,
    updatedAt: timestamp,
  });
  await send(phone, 'phone');
  const first = await syncCloudData(phone, []);
  expect(first.snapshot).not.toContain('dark');
  const second = await syncCloudData(pad, [first.snapshot]);
  expect(second.conflict).toBe(false);
  expect(await pad.players.count()).toBe(5);
  expect(await pad.teamMemberships.count()).toBe(4);
  expect((await pad.games.get('petanque'))?.favorite).toBe(true);
  expect(await pad.readLanguage()).toBe('en');
  expect(await pad.readOrCreateDeviceId('new')).toBe('pad');
  expect((await pad.matchProjections.get('match'))?.status).toBe('in_progress');
  await send(pad, 'pad', 1);
  await new CatalogRepository(pad).setFavorite('petanque', false);
  await new LocalRepository(pad).updatePlayer(
    'alice',
    { displayName: 'Al', color: '#abcdef', isGuest: true },
    1,
    timestamp,
  );
  const latest = await syncCloudData(pad, [first.snapshot]);
  const merged = await syncCloudData(phone, [latest.snapshot, second.snapshot]);
  expect(merged.conflict).toBe(false);
  expect((await phone.games.get('petanque'))?.favorite).toBe(false);
  expect((await phone.players.get('extra'))?.avatarImage).toBe(localPhoto);
  expect((await phone.players.get('alice'))?.displayName).toBe('Al');
  expect((await phone.matchProjections.get('match'))?.status).toBe('paused');
  expect(await phone.readTheme()).toBe('dark');
  expect((await syncCloudData(phone, [first.snapshot, latest.snapshot])).snapshot).toBe(
    merged.snapshot,
  );
  const noPhoto = await new BackupRepository(phone).export(timestamp, { includePhotos: false });
  expect(noPhoto).not.toContain(localPhoto);
  expect(
    JSON.parse(noPhoto).tables.players.find((p: { id: string }) => p.id === 'extra').avatar,
  ).toBe('initials');
});

it('preserves both branches when devices independently score the same match', async () => {
  const a = database(),
    b = database();
  await seedJournal(a);
  await syncCloudData(b, [(await syncCloudData(a, [])).snapshot]);
  await send(a, 'phone');
  await send(b, 'pad');
  await send(b, 'pad', 1);
  const result = await syncCloudData(a, [(await syncCloudData(b, [])).snapshot]);
  expect(result.conflict).toBe(true);
  expect((await a.scoreEvents.toArray()).map((x) => x.id)).toEqual(['phone0']);
  expect((await syncCloudData(b, [result.snapshot])).conflict).toBe(true);
  expect(await b.scoreEvents.count()).toBe(2);
});

it('propagates deletions without resurrecting stale games and rolls back an invalid peer', async () => {
  const a = database(),
    b = database(),
    c = database();
  await seedJournal(a);
  await send(a, 'phone');
  const stale = (await syncCloudData(a, [])).snapshot;
  await syncCloudData(b, [stale]);
  await syncCloudData(c, [stale]);
  await send(c, 'pad', 1);
  await new MatchJournal(a).deleteMatch({
    matchId: 'match',
    deviceId: 'phone',
    actorPlayerId: 'alice',
    expectedVersion: 1,
  });
  await a.deviceSettings.put({ key: 'removedMatches', value: JSON.stringify([['match', 1]]) });
  const deletion = (await syncCloudData(a, [])).snapshot;
  expect((await syncCloudData(c, [deletion])).conflict).toBe(true);
  expect(await c.matches.count()).toBe(1);
  const updated = await syncCloudData(b, [deletion, stale]);
  expect(await b.matches.count()).toBe(0);
  expect(await b.scoreEvents.count()).toBe(0);
  expect(await b.matchProjections.count()).toBe(0);
  expect((await syncCloudData(b, [stale])).snapshot).toBe(updated.snapshot);
  const bad = JSON.parse(stale);
  bad.removed = [['match', -2]];
  await expect(syncCloudData(c, [updated.snapshot, JSON.stringify(bad)])).rejects.toThrow();
  expect(await c.scoreEvents.count()).toBe(2);
});

it('only accesses cloud files after opt-in and retries pending downloads without dropping local data', async () => {
  const db = database();
  const api = {
    status: vi.fn(async () => ({ enabled: false })),
    configure: vi.fn(async ({ enabled }: { enabled: boolean }) => ({ enabled })),
    read: vi.fn(async () => ({ snapshots: [] as string[] })),
    write: vi.fn(async () => {}),
  };
  const sync = new CloudSync(db, api);
  await sync.run('init');
  await sync.run();
  expect(api.read).not.toHaveBeenCalled();
  api.read.mockRejectedValueOnce({ code: 'PENDING' });
  await sync.run(true);
  expect(get(sync).status).toBe('pending');
  expect(api.write).not.toHaveBeenCalled();
  await seedJournal(db);
  api.write.mockRejectedValueOnce(new Error('offline'));
  await sync.run();
  expect(get(sync).status).toBe('error');
  expect(await db.matches.count()).toBe(1);
  await sync.run();
  expect(get(sync).status).toBe('ready');
  await sync.run(false);
  await sync.run();
  expect(api.read).toHaveBeenCalledTimes(3);
  expect(get(sync).enabled).toBe(false);
});

it('merges saved setups by ID and propagates removal even if another device is offline', async () => {
  const storage = new Map<string, string>();
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => storage.get(key) ?? null,
    setItem: (key: string, value: string) => storage.set(key, value),
  });
  const key = 'scoretrackrr.setup-presets.v1';
  const setup = { id: 'a', name: 'First', gameId: 'petanque', options: { target: 13 } };
  const phone = database(),
    pad = database();
  storage.set(key, JSON.stringify([setup]));
  const a = await syncCloudData(phone, []);
  storage.set(key, JSON.stringify([{ ...setup, id: 'b' }]));
  await syncCloudData(pad, [a.snapshot]);
  expect(JSON.parse(storage.get(key)!)).toHaveLength(2);
  storage.set('scoretrackrr.removed-presets.v1', '["a"]');
  const b = await syncCloudData(pad, [a.snapshot]);
  storage.clear();
  await syncCloudData(phone, [b.snapshot, a.snapshot]);
  expect(JSON.parse(storage.get(key)!)).toEqual([{ ...setup, id: 'b' }]);
});

it('checks iCloud on foreground and after local changes, and stops when detached', async () => {
  const db = database();
  const api = {
    status: vi.fn(async () => ({ enabled: true })),
    configure: vi.fn(),
    read: vi.fn(async () => ({ snapshots: [] })),
    write: vi.fn(async () => {}),
  };
  const sync = new CloudSync(db, api);
  vi.stubGlobal('document', Object.assign(new EventTarget(), { visibilityState: 'visible' }));
  vi.stubGlobal('window', new EventTarget());
  await sync.run('init');
  const run = vi.spyOn(sync, 'run').mockResolvedValue();
  vi.useFakeTimers();
  const detach = sync.listen();
  window.dispatchEvent(new Event('online'));
  expect(run).toHaveBeenCalledTimes(1);
  window.dispatchEvent(new Event('scoretrackrr:preference'));
  vi.advanceTimersByTime(2500);
  expect(run).toHaveBeenCalledTimes(2);
  document.dispatchEvent(new Event('visibilitychange'));
  detach();
  vi.advanceTimersByTime(60000);
  expect(run).toHaveBeenCalledTimes(3);
});
