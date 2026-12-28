import 'fake-indexeddb/auto';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { get } from 'svelte/store';
import { CloudSync, startCloudSync } from '#lib/application/icloud';
import { prepareUpload, type CloudFile } from '#lib/storage/cloud-sync';
import { BackupRepository } from '#lib/storage/backup';
import { CatalogRepository } from '#lib/storage/catalog';
import { LocalRepository } from '#lib/storage/repository';
import { readPresets, savePresets } from '#lib/application/setup-presets';
import { LocalDatabase, MatchJournal, seedJournal, timestamp } from '../fixtures/journal';

const capacitor = vi.hoisted(() => ({ getPlatform: vi.fn(), registerPlugin: vi.fn() }));
vi.mock('@capacitor/core', () => ({
  Capacitor: capacitor,
  registerPlugin: capacitor.registerPlugin,
}));

const opened: LocalDatabase[] = [];
function database() {
  const db = new LocalDatabase(crypto.randomUUID());
  opened.push(db);
  return db;
}
const entries = new Map<string, string>();
beforeEach(() => {
  entries.clear();
  vi.stubGlobal('localStorage', {
    get length() {
      return entries.size;
    },
    key: (i: number) => [...entries.keys()][i] ?? null,
    getItem: (key: string) => entries.get(key) ?? null,
    setItem: (key: string, value: string) => entries.set(key, value),
    removeItem: (key: string) => entries.delete(key),
  });
});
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
const setup = { id: 'a', name: 'First', gameId: 'petanque', options: { target: 13 } };
const localPhoto = 'data:image/jpeg;base64,/9j/AA==';
const accept = async () => 0;

function bridge(snapshots: CloudFile[] = []) {
  let bindingId: string | undefined = crypto.randomUUID();
  let revision: string | undefined;
  return {
    status: vi.fn(async (): Promise<{ enabled: boolean; bindingId?: string }> => ({
      enabled: !!bindingId,
      bindingId,
    })),
    configure: vi.fn(async ({ enabled }: { enabled: boolean }) => {
      bindingId = enabled ? (bindingId ?? crypto.randomUUID()) : undefined;
      return { enabled, bindingId };
    }),
    read: vi.fn(
      async (options?: {
        knownRevision: string;
      }): Promise<{ snapshots: CloudFile[]; revision?: string }> => ({
        snapshots:
          options && (!revision || options.knownRevision === revision) ? [] : [...snapshots],
        revision,
      }),
    ),
    write: vi.fn(
      async ({ snapshot, expectedRevision }: { snapshot: string; expectedRevision?: string }) => {
        if (expectedRevision && expectedRevision !== (revision ?? 'missing'))
          throw { code: 'CONFLICT' };
        snapshots.splice(0, snapshots.length, { snapshot, modifiedAt: timestamp });
        revision = crypto.randomUUID().replaceAll('-', '').repeat(2);
        return { revision };
      },
    ),
  };
}

it('waits for a successful initial transfer before reacting to edits, reconnection or foreground', async () => {
  const db = database();
  const api = bridge();
  vi.stubGlobal('document', Object.assign(new EventTarget(), { visibilityState: 'visible' }));
  vi.stubGlobal('window', new EventTarget());
  capacitor.getPlatform.mockReturnValueOnce('android').mockReturnValueOnce('ios');
  capacitor.registerPlugin.mockReturnValue(api);
  expect(startCloudSync(db)).toBeUndefined();
  expect(capacitor.registerPlugin).not.toHaveBeenCalled();
  const sync = startCloudSync(db)!;
  try {
    await vi.waitFor(() => expect(get(sync)).toEqual({ enabled: true, status: 'idle' }));
    await sync.configure(false);
    await sync.transfer('pull', accept);
    api.configure.mockRejectedValueOnce(new Error('iCloud Drive unavailable'));
    await sync.configure(true);
    expect(get(sync)).toEqual({ enabled: false, status: 'error' });
    await sync.configure(true);
    await seedJournal(db);
    vi.useFakeTimers();
    window.dispatchEvent(new Event('online'));
    window.dispatchEvent(new Event('scoretrackrr:preference'));
    document.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(65000);
    expect(get(sync).enabled).toBe(true);
    expect(api.read).not.toHaveBeenCalled();
    expect(api.write).not.toHaveBeenCalled();
  } finally {
    sync.stop();
  }
});

it('previews and pushes only the local copy, then replaces the other library without merging or changing device preferences', async () => {
  const phone = database(),
    pad = database();
  await seedJournal(phone);
  await phone.readOrCreateDeviceId('phone');
  await phone.saveTheme('dark');
  await pad.readOrCreateDeviceId('pad');
  await pad.saveLanguage('en');
  await new CatalogRepository(phone).initialize(timestamp);
  await new CatalogRepository(phone).setFavorite('petanque', true);
  await new LocalRepository(phone).createPlayer({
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
  await send(phone, 'phone', 1);
  savePresets([setup]);
  const api = bridge();
  const upload = new CloudSync(phone, api);
  await upload.configure();
  const cancel = vi.fn(async () => undefined);
  await upload.transfer('push', cancel);
  expect(cancel).toHaveBeenCalledWith([
    expect.objectContaining({ players: 5, teams: 2, matches: 1, favorites: 1, presets: 1 }),
  ]);
  expect(api.write).not.toHaveBeenCalled();
  await upload.transfer('push', accept);
  expect(get(upload).status).toBe('sent');
  expect(api.read).not.toHaveBeenCalled();
  expect(api.write).toHaveBeenCalledOnce();
  const { snapshot } = api.write.mock.calls[0]![0];
  expect(snapshot).not.toContain('dark');
  expect(snapshot).toContain(localPhoto);

  await new LocalRepository(pad).createPlayer({
    id: 'pad-only',
    displayName: 'Pad',
    isGuest: false,
    color: '#123456',
    createdAt: timestamp,
    updatedAt: timestamp,
  });
  savePresets([{ ...setup, id: 'other' }]);
  entries.set('scoretrackrr.entry.match', 'draft');
  entries.set('scoretrackrr.darts-sound', 'false');
  const download = new CloudSync(pad, api);
  await download.configure();
  await download.transfer('pull', cancel);
  expect(await pad.players.count()).toBe(1);
  expect(readPresets()[0]?.id).toBe('other');
  await download.transfer('pull', accept);
  expect(get(download).status).toBe('received');
  expect(api.write).toHaveBeenCalledOnce();
  expect(await pad.players.count()).toBe(5);
  expect(await pad.players.get('pad-only')).toBeUndefined();
  expect((await pad.players.get('extra'))?.avatarImage).toBe(localPhoto);
  expect(await pad.teamMemberships.count()).toBe(4);
  expect((await pad.games.get('petanque'))?.favorite).toBe(true);
  expect(await pad.readLanguage()).toBe('en');
  expect(await pad.readOrCreateDeviceId('new')).toBe('pad');
  expect((await pad.matchProjections.get('match'))?.status).toBe('paused');
  expect(await pad.scoreEvents.count()).toBe(2);
  expect(entries.has('scoretrackrr.entry.match')).toBe(false);
  expect(entries.get('scoretrackrr.darts-sound')).toBe('false');
  expect(readPresets()).toEqual([setup]);
  const noPhoto = await new BackupRepository(pad).export(timestamp, { includePhotos: false });
  expect(noPhoto).not.toContain(localPhoto);
  expect(
    JSON.parse(noPhoto).tables.players.find((p: { id: string }) => p.id === 'extra').avatar,
  ).toBe('initials');
});

it('selects one dated legacy copy, even if a newer one or a damaged file exists', async () => {
  const db = database(),
    target = database();
  await seedJournal(db);
  const old = JSON.parse((await prepareUpload(db)).snapshot);
  const legacy = JSON.stringify({ ...old, version: 1, removed: [], removedPresets: [] });
  await send(db, 'phone');
  await send(db, 'phone', 1);
  const newest = (await prepareUpload(db)).snapshot;
  const newer = '2026-12-01T10:00:00.000Z';
  const api = bridge([
    { snapshot: legacy, modifiedAt: timestamp },
    { snapshot: 'bad', modifiedAt: newer },
    { snapshot: newest, modifiedAt: newer },
  ]);
  const sync = new CloudSync(target, api);
  await sync.configure();
  await sync.transfer('pull', accept);
  expect(await target.scoreEvents.count()).toBe(2);
  const pick = vi.fn(async () => 1);
  await sync.transfer('pull', pick);
  expect(pick).toHaveBeenCalledWith([
    expect.objectContaining({ modifiedAt: newer }),
    expect.objectContaining({ modifiedAt: timestamp }),
  ]);
  expect(await target.scoreEvents.count()).toBe(0);
  expect((await target.matchProjections.get('match'))?.status).toBe('draft');
  expect(api.write).not.toHaveBeenCalled();
});

it('keeps both sides intact on missing, pending, corrupt or empty transfers and on write failure', async () => {
  const db = database(),
    api = bridge();
  const sync = new CloudSync(db, api);
  await sync.configure();
  await sync.transfer('push', accept);
  expect(get(sync).status).toBe('empty');
  expect(api.write).not.toHaveBeenCalled();
  await seedJournal(db);
  const confirm = vi.fn(accept);
  await sync.transfer('pull', confirm);
  expect(get(sync).status).toBe('missing');
  api.read.mockRejectedValueOnce({ code: 'PENDING' });
  await sync.transfer('pull', confirm);
  expect(get(sync).status).toBe('pending');
  const bad = JSON.parse((await prepareUpload(db)).snapshot);
  const data = JSON.parse(bad.backup);
  data.tables.players = [];
  bad.backup = JSON.stringify(data);
  api.read.mockResolvedValueOnce({
    snapshots: [{ snapshot: JSON.stringify(bad), modifiedAt: timestamp }],
  });
  await sync.transfer('pull', confirm);
  expect(get(sync).status).toBe('invalid');
  expect(confirm).not.toHaveBeenCalled();
  expect(api.write).not.toHaveBeenCalled();
  api.write.mockRejectedValueOnce(new Error('offline'));
  await sync.transfer('push', confirm);
  expect(get(sync).status).toBe('error');
  expect(await db.matches.count()).toBe(1);
  expect(await db.players.count()).toBe(4);
});

it('does not replace data after an account switch, during an active match or on overlapping requests', async () => {
  const db = database(),
    source = database();
  await seedJournal(source);
  const api = bridge([{ snapshot: (await prepareUpload(source)).snapshot, modifiedAt: timestamp }]);
  const sync = new CloudSync(db, api);
  await sync.configure();
  api.status.mockResolvedValueOnce({ enabled: false });
  await sync.transfer('pull', accept);
  expect(get(sync)).toEqual({ status: 'error', enabled: false });
  expect(await db.players.count()).toBe(0);
  await sync.configure(true);
  await seedJournal(db);
  await sync.transfer('pull', async () => {
    await sync.transfer('push', accept);
    await send(db, 'pad');
    return 0;
  });
  expect(api.write).not.toHaveBeenCalled();
  expect(get(sync).status).toBe('active');
  await sync.transfer('pull', accept);
  expect(api.read).toHaveBeenCalledTimes(2);
  expect(await db.scoreEvents.count()).toBe(1);
});

it('rolls back the entire library if saved setups cannot be written', async () => {
  const db = database(),
    source = database();
  await seedJournal(db);
  await send(db, 'pad');
  await send(db, 'pad', 1);
  savePresets([setup]);
  const api = bridge([{ snapshot: (await prepareUpload(source)).snapshot, modifiedAt: timestamp }]);
  savePresets([]);
  entries.set('scoretrackrr.entry.match', 'pending');
  vi.spyOn(localStorage, 'setItem').mockImplementationOnce(() => {
    throw new Error('quota');
  });
  const sync = new CloudSync(db, api);
  await sync.configure();
  await sync.transfer('pull', accept);
  expect(get(sync).status).toBe('error');
  expect(await db.scoreEvents.count()).toBe(2);
  expect((await db.matchProjections.get('match'))?.status).toBe('paused');
  expect(readPresets()).toEqual([]);
  expect(entries.get('scoretrackrr.entry.match')).toBe('pending');
  expect(api.write).not.toHaveBeenCalled();
});

async function linkedDevices() {
  const phone = database(),
    pad = database(),
    api = bridge();
  const first = new CloudSync(phone, api),
    second = new CloudSync(pad, api);
  await seedJournal(phone);
  await first.configure();
  await first.transfer('push', accept);
  await second.configure();
  await second.transfer('pull', accept);
  expect(get(first).automatic).toBe(true);
  expect(get(second).automatic).toBe(true);
  return { phone, pad, api, first, second };
}

it('syncs both ways after confirmation, resumes on launch and never echoes a received library', async () => {
  const { phone, pad, api, first, second } = await linkedDevices();
  await pad.saveTheme('dark');
  await first.refresh();
  await second.refresh();
  expect(api.write).toHaveBeenCalledOnce();
  await phone.players.update('alice', { displayName: 'Alice Phone' });
  await first.refresh();
  expect(api.write.mock.calls[1]?.[0].expectedRevision).toMatch(/^[a-f0-9]{64}$/);
  const reopened = new CloudSync(pad, api);
  await reopened.configure();
  expect(get(reopened).status).toBe('received');
  expect((await pad.players.get('alice'))?.displayName).toBe('Alice Phone');
  expect(await pad.readTheme()).toBe('dark');
  await reopened.refresh();
  expect(api.write).toHaveBeenCalledTimes(2);
  await pad.players.update('alice', { displayName: 'Alice Pad' });
  await reopened.refresh();
  await first.refresh(false);
  expect((await phone.players.get('alice'))?.displayName).toBe('Alice Pad');
  await first.refresh();
  expect(get(first).status).toBe('synced');
  expect(api.write).toHaveBeenCalledTimes(3);
  expect(api.write.mock.calls[2]![0].snapshot).not.toContain('cloudCheckpoint');
});

it('preserves independent edits until the user chooses the source and then resumes', async () => {
  const { phone, pad, api, first, second } = await linkedDevices();
  await phone.players.update('alice', { displayName: 'Phone' });
  await pad.players.update('alice', { displayName: 'Pad' });
  await first.refresh();
  await second.refresh();
  expect(get(second).status).toBe('conflict');
  expect((await pad.players.get('alice'))?.displayName).toBe('Pad');
  expect(api.write).toHaveBeenCalledTimes(2);
  const restarted = new CloudSync(pad, api);
  await restarted.configure();
  expect(get(restarted).status).toBe('conflict');
  await restarted.transfer('push', accept);
  await first.refresh();
  expect((await phone.players.get('alice'))?.displayName).toBe('Pad');
  await phone.players.update('lucas', { displayName: 'Next' });
  await first.refresh();
  await restarted.refresh();
  expect((await pad.players.get('lucas'))?.displayName).toBe('Next');
});

it('suspends sync during play and only replaces a paused library without a local draft', async () => {
  const { phone, pad, api, first, second } = await linkedDevices();
  await send(phone, 'phone');
  await first.refresh();
  expect(get(first).status).toBe('active');
  expect(api.write).toHaveBeenCalledOnce();
  await send(phone, 'phone', 1);
  await first.refresh();
  expect(get(first).status).toBe('sent');
  entries.set('scoretrackrr.entry.match', 'score not committed');
  await second.refresh();
  expect(get(second).status).toBe('draft');
  expect(entries.get('scoretrackrr.entry.match')).toBe('score not committed');
  expect(await pad.scoreEvents.count()).toBe(0);
  entries.delete('scoretrackrr.entry.match');
  await second.refresh(false);
  expect((await pad.matchProjections.get('match'))?.status).toBe('paused');
  expect(await pad.scoreEvents.count()).toBe(2);
});

it('retries pending downloads and failed uploads without overwriting a missing or invalid file', async () => {
  const { phone, pad, api, first, second } = await linkedDevices();
  await phone.players.update('alice', { displayName: 'Offline' });
  api.read.mockResolvedValueOnce({ snapshots: [] });
  await first.refresh();
  expect(get(first).status).toBe('missing');
  api.read.mockResolvedValueOnce({
    snapshots: [{ snapshot: 'broken', modifiedAt: timestamp }],
    revision: 'a'.repeat(64),
  });
  await first.refresh(false);
  expect(get(first).status).toBe('invalid');
  expect(api.write).toHaveBeenCalledOnce();
  api.write.mockRejectedValueOnce({ code: 'CONFLICT' });
  await first.refresh(false);
  expect(get(first).status).toBe('conflict');
  api.write.mockRejectedValueOnce({ code: 'UNRESOLVED' });
  await first.refresh(false);
  expect(get(first).status).toBe('unresolved');
  api.write.mockRejectedValueOnce(new Error('offline'));
  await first.refresh(false);
  expect(get(first).status).toBe('error');
  await first.refresh(false);
  expect(get(first).status).toBe('sent');
  api.read.mockRejectedValueOnce({ code: 'PENDING' });
  await second.refresh(false);
  expect(get(second).status).toBe('pending');
  await second.refresh(false);
  expect((await pad.players.get('alice'))?.displayName).toBe('Offline');
});

it('does not continue syncing after disabling, switching accounts or cancelling the first transfer', async () => {
  const { phone, api, first } = await linkedDevices();
  await first.configure(false);
  await phone.players.update('alice', { displayName: 'Local' });
  await first.configure(true);
  await first.transfer('push', async () => undefined);
  await first.refresh();
  expect(get(first).automatic).toBeUndefined();
  expect(api.write).toHaveBeenCalledOnce();
  await first.transfer('push', accept);
  api.status.mockResolvedValueOnce({ enabled: true, bindingId: crypto.randomUUID() });
  await first.refresh();
  expect(get(first)).toEqual({ status: 'error', enabled: false });
  const other = bridge();
  const reopened = new CloudSync(phone, other);
  await reopened.configure();
  expect(get(reopened).automatic).toBeUndefined();
  expect(other.read).not.toHaveBeenCalled();
  expect(other.write).not.toHaveBeenCalled();
});

it('detects changes committed locally while the shared file was being downloaded', async () => {
  const { phone, pad, api, first, second } = await linkedDevices();
  await phone.players.update('alice', { displayName: 'Phone' });
  await first.refresh();
  const remote = await api.read();
  api.read.mockImplementationOnce(async () => {
    await pad.players.update('alice', { displayName: 'Local change' });
    return remote;
  });
  await second.refresh(false);
  expect(get(second).status).toBe('conflict');
  expect((await pad.players.get('alice'))?.displayName).toBe('Local change');
  await second.transfer('pull', accept);
  expect((await pad.players.get('alice'))?.displayName).toBe('Phone');
});

it('propagates the last deletion only after an initial nonempty transfer', async () => {
  const phone = database(),
    pad = database(),
    api = bridge();
  await new CatalogRepository(phone).initialize(timestamp);
  const sync = new CloudSync(phone, api);
  await sync.configure();
  await sync.transfer('push', accept);
  expect(get(sync).status).toBe('empty');
  expect(get(sync).automatic).toBeUndefined();
  await new CatalogRepository(phone).setFavorite('petanque', true);
  await sync.transfer('push', accept);
  const receive = new CloudSync(pad, api);
  await receive.configure();
  await receive.transfer('pull', accept);
  await new CatalogRepository(phone).setFavorite('petanque', false);
  await sync.refresh();
  await receive.refresh();
  expect(get(receive).status).toBe('received');
  expect((await pad.games.get('petanque'))?.favorite).toBe(false);
});

it('coalesces committed edits from another Dexie connection and retries on reconnect', async () => {
  const { phone, api, first } = await linkedDevices();
  const ui = new LocalDatabase(phone.name);
  const network = { onLine: false };
  vi.stubGlobal('navigator', network);
  vi.stubGlobal('document', Object.assign(new EventTarget(), { visibilityState: 'visible' }));
  vi.stubGlobal('window', new EventTarget());
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
  first.listen();
  try {
    await ui.players.update('alice', { displayName: 'Alice offline' });
    await vi.advanceTimersByTimeAsync(1500);
    expect(get(first).status).toBe('offline');
    expect(api.write).toHaveBeenCalledOnce();
    network.onLine = true;
    window.dispatchEvent(new Event('online'));
    await vi.waitFor(() => expect(api.write).toHaveBeenCalledTimes(2));
    await ui.players.update('alice', { displayName: 'Alice 1' });
    await ui.players.update('alice', { displayName: 'Alice 2' });
    savePresets([setup]);
    window.dispatchEvent(new Event('scoretrackrr:preference'));
    await vi.advanceTimersByTimeAsync(1500);
    await vi.waitFor(() => expect(api.write).toHaveBeenCalledTimes(3));
    const uploaded = JSON.parse(api.write.mock.calls[2]![0].snapshot);
    expect(uploaded.backup).toContain('Alice 2');
    expect(uploaded.presets).toEqual([setup]);
    await vi.advanceTimersByTimeAsync(3000);
    expect(api.write).toHaveBeenCalledTimes(3);
  } finally {
    first.stop();
    ui.close();
  }
});

it('receives changes while visible and on foreground, and stops polling when disabled', async () => {
  const { phone, pad, api, first, second } = await linkedDevices();
  const page = Object.assign(new EventTarget(), { visibilityState: 'visible' });
  vi.stubGlobal('document', page);
  vi.stubGlobal('window', new EventTarget());
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
  second.listen();
  try {
    await phone.players.update('alice', { displayName: 'Alice first' });
    await first.refresh();
    await vi.advanceTimersByTimeAsync(20_000);
    await vi.waitFor(async () =>
      expect((await pad.players.get('alice'))?.displayName).toBe('Alice first'),
    );
    page.visibilityState = 'hidden';
    page.dispatchEvent(new Event('visibilitychange'));
    await phone.players.update('alice', { displayName: 'Alice second' });
    await first.refresh();
    await vi.advanceTimersByTimeAsync(40_000);
    expect((await pad.players.get('alice'))?.displayName).toBe('Alice first');
    page.visibilityState = 'visible';
    page.dispatchEvent(new Event('visibilitychange'));
    await vi.waitFor(async () =>
      expect((await pad.players.get('alice'))?.displayName).toBe('Alice second'),
    );
    await second.configure(false);
    api.read.mockClear();
    await vi.advanceTimersByTimeAsync(40_000);
    window.dispatchEvent(new Event('online'));
    expect(api.read).not.toHaveBeenCalled();
  } finally {
    second.stop();
  }
});

it('recovers a completed upload after an interruption without duplicating it or discarding a draft', async () => {
  const { phone, api } = await linkedDevices();
  await phone.players.update('alice', { displayName: 'Already uploaded' });
  await api.write({ snapshot: (await prepareUpload(phone)).snapshot });
  entries.set('scoretrackrr.entry.match', 'uncommitted draft');
  const restarted = new CloudSync(phone, api);
  await restarted.configure();
  await restarted.refresh();
  expect(get(restarted).status).toBe('synced');
  expect(api.write).toHaveBeenCalledTimes(2);
  expect(entries.get('scoretrackrr.entry.match')).toBe('uncommitted draft');
});

it('requires a new initial choice if the stored checkpoint is damaged', async () => {
  const { phone, api } = await linkedDevices();
  await phone.deviceSettings.put({ key: 'cloudCheckpoint', value: 'incomplete' });
  api.read.mockClear();
  const restarted = new CloudSync(phone, api);
  await restarted.configure();
  await restarted.refresh();
  expect(get(restarted).automatic).toBeUndefined();
  expect(api.read).not.toHaveBeenCalled();
  expect(api.write).toHaveBeenCalledOnce();
});
