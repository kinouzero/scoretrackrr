import { mobileStorage } from '#lib/application/mobile-status';

export async function init() {
  if (import.meta.env.MODE !== 'mobile') return;
  try {
    const [{ LocalDatabase }, { MobileRecovery }, { recoveryFiles }] = await Promise.all([
      import('#lib/storage/database'),
      import('#lib/storage/mobile-recovery'),
      import('#lib/storage/mobile-files'),
    ]);
    const recovery = new MobileRecovery(
      new LocalDatabase(),
      recoveryFiles,
      localStorage,
      (failed) => mobileStorage.set(failed ? 'warning' : 'ready'),
    );
    await recovery.initialize();
    recovery.listen();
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
