import { Capacitor, registerPlugin } from '@capacitor/core';
import { writable } from 'svelte/store';
import type { LocalDatabase } from '#lib/storage/database';
import {
  ActiveMatch,
  EmptyLibrary,
  prepareDownload,
  prepareUpload,
  replaceLibrary,
  requirePaused,
  type CloudFile,
  type CloudSummary,
} from '#lib/storage/cloud-sync';

interface CloudBridge {
  status(): Promise<{ enabled: boolean }>;
  configure(options: { enabled: boolean }): Promise<{ enabled: boolean }>;
  read(): Promise<{ snapshots: CloudFile[] }>;
  write(options: { snapshot: string }): Promise<void>;
}
export type Direction = 'push' | 'pull';
export type ConfirmTransfer = (copies: CloudSummary[]) => Promise<number | undefined>;
type CloudState =
  | 'idle'
  | 'busy'
  | 'sent'
  | 'received'
  | 'pending'
  | 'active'
  | 'empty'
  | 'missing'
  | 'invalid'
  | 'error';

export class CloudSync {
  private enabled = false;
  private running = false;
  private state = writable<{ enabled: boolean; status: CloudState }>({
    enabled: false,
    status: 'idle',
  });
  readonly subscribe = this.state.subscribe;
  constructor(
    private db: LocalDatabase,
    private bridge: CloudBridge,
  ) {}

  private async run(action: () => Promise<CloudState>) {
    if (this.running) return;
    this.running = true;
    this.state.set({ enabled: this.enabled, status: 'busy' });
    let status: CloudState;
    try {
      status = await action();
    } catch (error) {
      if (error instanceof ActiveMatch) status = 'active';
      else if (error instanceof EmptyLibrary) status = 'empty';
      else status = (error as { code?: string })?.code === 'PENDING' ? 'pending' : 'error';
    } finally {
      this.running = false;
    }
    this.state.set({ enabled: this.enabled, status });
  }

  configure(enabled?: boolean) {
    return this.run(async () => {
      const config =
        enabled === undefined
          ? await this.bridge.status()
          : await this.bridge.configure({ enabled });
      this.enabled = config.enabled;
      return 'idle';
    });
  }

  async transfer(direction: Direction, confirm: ConfirmTransfer) {
    if (!this.enabled) return;
    await this.run(async () => {
      if (direction === 'push') {
        const { preview, snapshot } = await prepareUpload(this.db);
        if ((await confirm([preview])) !== 0) return 'idle';
        await this.bridge.write({ snapshot });
        return 'sent';
      }
      await requirePaused(this.db);
      const { snapshots } = await this.bridge.read();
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
      this.enabled = (await this.bridge.status()).enabled;
      if (!this.enabled) return 'error';
      await replaceLibrary(this.db, copies[selected]);
      return 'received';
    });
  }
}

export function startCloudSync(database: LocalDatabase) {
  if (Capacitor.getPlatform() !== 'ios') return;
  const sync = new CloudSync(database, registerPlugin<CloudBridge>('CloudSync'));
  void sync.configure();
  return sync;
}
