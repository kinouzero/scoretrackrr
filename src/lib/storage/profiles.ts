import { validateRecord } from './errors';

interface StoredProfile {
  isGuest?: unknown;
  avatar?: unknown;
  email?: unknown;
}

// Check the privacy constraints of older profiles before retiring their flag.
export function validateLegacyProfile(player: StoredProfile) {
  if ('isGuest' in player)
    validateRecord(
      typeof player.isGuest === 'boolean' &&
        (!player.isGuest || (player.email === undefined && player.avatar !== 'gravatar')),
    );
}

// IndexedDB and decoded backups supply detached rows. No revision or date changes.
export function readStoredProfile<T extends StoredProfile>(player: T) {
  if (player && 'isGuest' in player) {
    validateLegacyProfile(player);
    delete player.isGuest;
  }
  return player;
}
