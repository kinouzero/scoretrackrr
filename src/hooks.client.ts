import { cloudSync, mobileStorage } from '#lib/application/mobile-status';

export async function init() {
  if (import.meta.env.MODE !== 'mobile') return;
  try {
    const [{ LocalDatabase }, { MobileRecovery }, { recoveryFiles }] = await Promise.all([
      import('#lib/storage/database'),
      import('#lib/storage/mobile-recovery'),
      import('#lib/storage/mobile-files'),
    ]);
    const database = new LocalDatabase();
    const recovery = new MobileRecovery(database, recoveryFiles, localStorage, (failed) =>
      mobileStorage.set(failed ? 'warning' : 'ready'),
    );
    await recovery.initialize();
    recovery.listen();
    void import('#lib/application/icloud').then(({ startCloudSync }) =>
      cloudSync.set(startCloudSync(database)),
    );
    window.addEventListener('scoretrackrr:preference', () => recovery.schedule());
    window.addEventListener('pagehide', () => void recovery.flush());
    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'hidden') void recovery.flush();
    });
  } catch {
    // Don't seed a fresh database over a recovery file that could not be opened.
    mobileStorage.set('blocked');
  }
}
