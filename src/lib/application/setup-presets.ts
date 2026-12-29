import { isDraftValue, isRecord, readPreference, writePreference } from './local-preferences';
export interface SetupPreset {
  id: string;
  name: string;
  gameId: string;
  options: Record<string, unknown>;
}
const key = 'scoretrackrr.setup-presets.v1';
export const MAX_SETUP_PRESETS = 40;

export function isSetupPreset(item: unknown): item is SetupPreset {
  return (
    isRecord(item) &&
    typeof item.id === 'string' &&
    item.id.length <= 128 &&
    typeof item.name === 'string' &&
    item.name.trim().length > 0 &&
    item.name.length <= 60 &&
    typeof item.gameId === 'string' &&
    item.gameId.length <= 128 &&
    isRecord(item.options) &&
    isDraftValue(item.options)
  );
}
export function isSetupPresets(value: unknown): value is SetupPreset[] {
  return (
    Array.isArray(value) &&
    value.length <= MAX_SETUP_PRESETS &&
    value.every(isSetupPreset) &&
    new Set(value.map((item) => item.id)).size === value.length
  );
}
export function readPresets(): SetupPreset[] {
  return (readPreference(key, isSetupPresets) ?? []).map((preset) => {
    const versionId = preset.options.versionId;
    return preset.gameId === 'darts' &&
      typeof versionId === 'string' &&
      versionId.startsWith('cricket-')
      ? { ...preset, gameId: 'cricket' }
      : preset;
  });
}
export function savePresets(items: SetupPreset[]): boolean {
  return isSetupPresets(items) && writePreference(key, items);
}
