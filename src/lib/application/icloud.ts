import { Capacitor, registerPlugin } from '@capacitor/core';
import Dexie, { type ObservabilitySet } from 'dexie';
import { writable } from 'svelte/store';
import type { LocalDatabase } from '#lib/storage/database';
import {
  ActiveMatch,
  EmptyLibrary,
  LocalChanges,
  PendingDraft,
  prepareDownload,
  prepareUpload,
  readCheckpoint,
  replaceLibrary,
  requirePaused,
  saveCheckpoint,
  type CloudCheckpoint,
  type CloudFile,
  type CloudSummary,
} from '#lib/storage/cloud-sync';

type Binding = { enabled: boolean; bindingId?: string };
interface CloudBridge {
  status(): Promise<Binding>;
  configure(options: { enabled: boolean }): Promise<Binding>;
  read(options?: { knownRevision: string }): Promise<{ snapshots: CloudFile[]; revision?: string }>;
  write(options: { snapshot: string; expectedRevision?: string }): Promise<{ revision: string }>;
}
export type Direction = 'push' | 'pull';
export type ConfirmTransfer = (copies: CloudSummary[]) => Promise<number | undefined>;
type CloudState =
  | 'idle'
  | 'busy'
  | 'sent'
  | 'received'
  | 'synced'
  | 'conflict'
  | 'unresolved'
  | 'draft'
  | 'offline'
  | 'pending'
  | 'active'
  | 'empty'
  | 'missing'
  | 'invalid'
  | 'error';

function failure(error: unknown): CloudState {
  if (error instanceof ActiveMatch) return 'active';
  if (error instanceof EmptyLibrary) return 'empty';
  if (error instanceof PendingDraft) return 'draft';
  if (error instanceof LocalChanges) return 'conflict';
  switch ((error as { code?: string })?.code) {
    case 'PENDING':
      return 'pending';
    case 'CONFLICT':
      return 'conflict';
    case 'UNRESOLVED':
      return 'unresolved';
    default:
      return 'error';
  }
}

export class CloudSync {
  private bindingId?: string;
  private checkpoint?: CloudCheckpoint;
  private running = false;
  private background?: Promise<void>;
  private dirty = true;
  private unsubscribe?: () => void;
  private state = writable<{ enabled: boolean; automatic?: true; status: CloudState }>({
    enabled: false,
    status: 'idle',
  });
  readonly subscribe = this.state.subscribe;
  constructor(
    private db: LocalDatabase,
    private bridge: CloudBridge,
  ) {}

  private show(status: CloudState) {
    this.state.set({
      enabled: !!this.bindingId,
      ...(this.checkpoint && { automatic: true }),
      status,
    });
  }

  private async run(action: () => Promise<CloudState>, silent = false) {
    if (this.running) return;
    this.running = true;
    if (!silent) this.show('busy');
    let status: CloudState;
    try {
      status = await action();
    } catch (error) {
      status = failure(error);
    } finally {
      this.running = false;
    }
    this.show(status);
  }

  async configure(enabled?: boolean) {
    await this.background;
    await this.run(async () => {
      const config =
        enabled === undefined
          ? await this.bridge.status()
          : await this.bridge.configure({ enabled });
      this.bindingId = config.enabled ? config.bindingId : undefined;
      this.checkpoint = undefined;
      if (this.bindingId) this.checkpoint = await readCheckpoint(this.db, this.bindingId);
      else if (enabled === false) await this.db.deviceSettings.delete('cloudCheckpoint');
      return 'idle';
    });
    if (this.checkpoint) await this.refresh();
  }

  private async checkAccount() {
    const current = await this.bridge.status();
    if (!current.enabled || !current.bindingId || this.bindingId !== current.bindingId) {
      this.bindingId = undefined;
      this.checkpoint = undefined;
      throw new Error('iCloud account changed');
    }
    return current.bindingId;
  }

  private async send(copy: Awaited<ReturnType<typeof prepareUpload>>, expectedRevision?: string) {
    const bindingId = await this.checkAccount();
    const { revision } = await this.bridge.write({ snapshot: copy.snapshot, expectedRevision });
    const checkpoint = { bindingId, revision, digest: copy.digest };
    await saveCheckpoint(this.db, checkpoint);
    this.checkpoint = checkpoint;
  }

  async transfer(direction: Direction, confirm: ConfirmTransfer) {
    await this.background;
    if (!this.bindingId) return;
    await this.run(async () => {
      if (direction === 'push') {
        const copy = await prepareUpload(this.db, !!this.checkpoint);
        if ((await confirm([copy.preview])) !== 0) return 'idle';
        await this.send(copy);
        return 'sent';
      }
      await requirePaused(this.db);
      const { snapshots, revision } = await this.bridge.read();
      if (!snapshots.length) return 'missing';
      const copies = [];
      for (const file of snapshots) {
        try {
          copies.push(prepareDownload(file));
        } catch {
          // A damaged or empty legacy file must not hide another usable copy.
        }
      }
      if (!copies.length) return 'invalid';
      copies.sort((a, b) => Date.parse(b.preview.modifiedAt) - Date.parse(a.preview.modifiedAt));
      const selected = await confirm(copies.map(({ preview }) => preview));
      if (selected === undefined || !copies[selected]) return 'idle';
      const bindingId = await this.checkAccount();
      this.checkpoint = await replaceLibrary(this.db, copies[selected], {
        bindingId,
        revision: revision ?? 'missing',
      });
      return 'received';
    });
  }

  // A poll only checks the shared revision. Local changes and app resumes also
  // check the local content, including edits made while the app was offline.
  refresh(checkLocal = true) {
    if (checkLocal) this.dirty = true;
    if (!this.checkpoint || this.running) return this.background;
    const base = this.checkpoint;
    this.background = this.run(async () => {
      if (globalThis.navigator?.onLine === false) return 'offline';
      await requirePaused(this.db);
      const bindingId = await this.checkAccount();
      const { snapshots, revision } = await this.bridge.read({ knownRevision: base.revision });
      if (!revision && base.revision !== 'missing') return 'missing';
      if (revision && revision !== base.revision) {
        if (snapshots.length !== 1) return 'invalid';
        let copy;
        try {
          copy = prepareDownload(snapshots[0]!);
        } catch {
          return 'invalid';
        }
        await this.checkAccount();
        // Compare local state while holding the same transaction that replaces it.
        this.checkpoint = await replaceLibrary(this.db, copy, { bindingId, revision }, base);
        return 'received';
      }
      if (!this.dirty) return 'synced';
      this.dirty = false;
      try {
        const local = await prepareUpload(this.db, true);
        if (local.digest === base.digest) return 'synced';
        await requirePaused(this.db);
        await this.send(local, base.revision);
        return 'sent';
      } catch (error) {
        this.dirty = true;
        throw error;
      }
    }, true).finally(() => {
      this.background = undefined;
    });
    return this.background;
  }

  listen() {
    this.stop();
    let timer: ReturnType<typeof setTimeout> | undefined;
    const visible = () => document.visibilityState !== 'hidden';
    const schedule = () => {
      this.dirty = true;
      if (!this.checkpoint || timer || !visible()) return;
      timer = setTimeout(() => {
        timer = undefined;
        if (visible()) void this.refresh();
      }, 1200);
    };
    const prefix = 'idb://' + this.db.name + '/';
    const changed = (parts: ObservabilitySet) => {
      if (
        Object.keys(parts).some(
          (k) => k.startsWith(prefix) && !k.startsWith(prefix + 'deviceSettings/'),
        )
      )
        schedule();
    };
    const resume = () => {
      if (visible()) void this.refresh();
      else if (timer) {
        clearTimeout(timer);
        timer = undefined;
        void this.refresh();
      }
    };
    const poll = setInterval(() => {
      if (visible()) void this.refresh(false);
    }, 20_000);
    Dexie.on('storagemutated', changed);
    window.addEventListener('scoretrackrr:preference', schedule);
    window.addEventListener('online', resume);
    window.addEventListener('pageshow', resume);
    document.addEventListener('visibilitychange', resume);
    this.unsubscribe = () => {
      clearTimeout(timer);
      clearInterval(poll);
      Dexie.on.storagemutated.unsubscribe(changed);
      window.removeEventListener('scoretrackrr:preference', schedule);
      window.removeEventListener('online', resume);
      window.removeEventListener('pageshow', resume);
      document.removeEventListener('visibilitychange', resume);
    };
  }

  stop() {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
  }
}

export function startCloudSync(database: LocalDatabase) {
  if (Capacitor.getPlatform() !== 'ios') return;
  const sync = new CloudSync(database, registerPlugin<CloudBridge>('CloudSync'));
  sync.listen();
  if (import.meta.hot) import.meta.hot.dispose(() => sync.stop());
  void sync.configure();
  return sync;
}
