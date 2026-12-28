import Dexie, { type ObservabilitySet } from 'dexie';
import { feedbackKey } from '#lib/application/darts-preferences';
import type { PreferenceStorage } from '#lib/application/local-preferences';
import { normalizeLanguagePreference } from '#lib/domain/settings';
import { BackupRepository } from './backup';
import type { LocalDatabase } from './database';
import { validateRecord } from './errors';

export interface RecoveryFiles {
  read(): Promise<string | undefined>;
  replace(data: string): Promise<void>;
}

const preferences = [
  'scoretrackrr.setup-presets.v1',
  'scoretrackrr.removed-presets.v1',
  'scoretrackrr.darts-sound',
  feedbackKey,
];

export class MobileRecovery {
  private dirty = false;
  private running?: Promise<void>;
  private timer?: ReturnType<typeof setTimeout>;
  private backup: BackupRepository;

  constructor(
    private db: LocalDatabase,
    private files: RecoveryFiles,
    private storage: PreferenceStorage,
    private warn: (failed: boolean) => void,
  ) {
    this.backup = new BackupRepository(db);
  }

  // Runs before Svelte mounts any route or seeds the built-in catalog.
  async initialize() {
    const db = this.db;
    await db.open();
    const empty = await db.transaction('r', db.tables, async () => {
      for (const table of db.tables) if (await table.count()) return false;
      return true;
    });
    if (empty) {
      const file = await this.files.read();
      if (file !== undefined) await this.restore(file);
    }
    await db.readOrCreateDeviceId(crypto.randomUUID());
    // Reconcile changes committed just before a previous process was killed.
    this.dirty = true;
    await this.flush();
  }

  private async restore(file: string) {
    const saved = JSON.parse(file);
    validateRecord(
      saved?.version === 1 &&
        typeof saved.backup === 'string' &&
        typeof saved.deviceId === 'string' &&
        /^[a-zA-Z0-9-]{1,128}$/.test(saved.deviceId),
    );
    const language = normalizeLanguagePreference(saved.language);
    const settings = preferences.map((key) => {
      const raw =
        key === 'scoretrackrr.removed-presets.v1' || key === feedbackKey
          ? (saved.preferences?.[key] ?? null)
          : saved.preferences?.[key];
      validateRecord(raw === null || (typeof raw === 'string' && raw.length <= 100_000));
      return { key, raw };
    });
    await this.db.transaction('rw', this.db.tables, async () => {
      await this.backup.restore(saved.backup);
      await this.db.readOrCreateDeviceId(saved.deviceId);
      await this.db.saveLanguage(language);
      if (typeof saved.removedMatches === 'string')
        await this.db.deviceSettings.put({ key: 'removedMatches', value: saved.removedMatches });
    });
    for (const { key, raw } of settings) {
      if (raw !== null && this.storage.getItem(key) === null) this.storage.setItem(key, raw);
    }
  }

  private async snapshot() {
    const db = this.db;
    const saved = await db.transaction('r', db.tables, async () => ({
      version: 1,
      deviceId: (await db.deviceSettings.get('deviceId'))?.value,
      language: await db.readLanguage(),
      removedMatches: (await db.deviceSettings.get('removedMatches'))?.value,
      backup: await this.backup.export(new Date().toISOString()),
      preferences: Object.fromEntries(preferences.map((key) => [key, this.storage.getItem(key)])),
    }));
    validateRecord(!!saved.deviceId);
    await this.files.replace(JSON.stringify(saved));
  }

  // Keep the durable IndexedDB commit on the scoring path. Coalesce only the secondary copy.
  listen() {
    const changed = (parts: ObservabilitySet) => {
      if (Object.keys(parts).some((key) => key.startsWith(`idb://${this.db.name}/`)))
        this.schedule();
    };
    Dexie.on('storagemutated', changed);
    return () => {
      Dexie.on.storagemutated.unsubscribe(changed);
      clearTimeout(this.timer);
    };
  }

  schedule() {
    this.dirty = true;
    if (!this.timer) this.timer = setTimeout(() => void this.flush(), 750);
  }

  flush(): Promise<void> {
    clearTimeout(this.timer);
    this.timer = undefined;
    if (!this.running) {
      this.running = this.drain().finally(() => {
        this.running = undefined;
      });
    }
    return this.running;
  }

  private async drain() {
    while (this.dirty) {
      this.dirty = false;
      try {
        await this.snapshot();
        this.warn(false);
      } catch {
        this.dirty = true;
        this.warn(true);
        return;
      }
    }
  }
}
