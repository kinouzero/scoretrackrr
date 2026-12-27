import { Capacitor, registerPlugin } from '@capacitor/core';
import Dexie from 'dexie';
import { writable } from 'svelte/store';
import type { LocalDatabase } from '#lib/storage/database';
import { syncCloudData } from '#lib/storage/cloud-sync';

interface CloudBridge {
  status(): Promise<{ enabled: boolean }>;
  configure(options: { enabled: boolean }): Promise<{ enabled: boolean }>;
  read(): Promise<{ snapshots: string[] }>;
  write(options: { snapshot: string }): Promise<void>;
}
export type CloudState = 'off' | 'busy' | 'ready' | 'pending' | 'conflict' | 'error';

export class CloudSync {
  private enabled = false;
  private running = false;
  private timer?: ReturnType<typeof setTimeout>;
  private state = writable<{ enabled: boolean; status: CloudState }>({
    enabled: false,
    status: 'off',
  });
  readonly subscribe = this.state.subscribe;
  constructor(
    private db: LocalDatabase,
    private bridge: CloudBridge,
  ) {}

  private update(status: CloudState) {
    this.state.set({ enabled: this.enabled, status });
  }

  async run(action: 'init' | 'sync' | boolean = 'sync') {
    if (this.running || (action === 'sync' && !this.enabled)) return;
    this.running = true;
    this.update('busy');
    try {
      if (action !== 'sync') {
        const config =
          action === 'init'
            ? await this.bridge.status()
            : await this.bridge.configure({ enabled: action });
        this.enabled = config.enabled;
      }
      if (!this.enabled) {
        this.update('off');
        return;
      }
      const { snapshots } = await this.bridge.read();
      const { snapshot, conflict } = await syncCloudData(this.db, snapshots);
      await this.bridge.write({ snapshot });
      this.update(conflict ? 'conflict' : 'ready');
    } catch (error) {
      this.update((error as { code?: string })?.code === 'PENDING' ? 'pending' : 'error');
    } finally {
      this.running = false;
    }
  }

  listen() {
    const schedule = () => {
      if (!this.enabled) return;
      clearTimeout(this.timer);
      this.timer = setTimeout(() => void this.run(), 2500);
    };
    const foreground = () => {
      if (document.visibilityState === 'visible') void this.run();
    };
    const changed = (parts: Record<string, unknown>) => {
      if (Object.keys(parts).some((k) => k.startsWith('idb://' + this.db.name + '/'))) schedule();
    };
    Dexie.on('storagemutated', changed);
    document.addEventListener('visibilitychange', foreground);
    window.addEventListener('online', foreground);
    window.addEventListener('scoretrackrr:preference', schedule);
    const interval = setInterval(foreground, 60000);
    return () => {
      clearInterval(interval);
      clearTimeout(this.timer);
      Dexie.on.storagemutated.unsubscribe(changed);
      document.removeEventListener('visibilitychange', foreground);
      window.removeEventListener('online', foreground);
      window.removeEventListener('scoretrackrr:preference', schedule);
    };
  }
}

export function startCloudSync(database: LocalDatabase) {
  if (Capacitor.getPlatform() !== 'ios') return;
  const sync = new CloudSync(database, registerPlugin<CloudBridge>('CloudSync'));
  sync.listen();
  void sync.run('init');
  return sync;
}
