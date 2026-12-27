import { isDraftValue, isRecord, readPreference, writePreference } from './local-preferences';
export interface SetupPreset {
  id: string;
  name: string;
  gameId: string;
  options: Record<string, unknown>;
}
const key = 'scoretrackrr.setup-presets.v1';
export const removedPresetsKey = 'scoretrackrr.removed-presets.v1';
export function validRemovedPresets(value: unknown): value is string[] {
  return (
    Array.isArray(value) &&
    value.length <= 5000 &&
    value.every((id) => typeof id === 'string' && id.length <= 128)
  );
}
export function readRemovedPresets() {
  return readPreference(removedPresetsKey, validRemovedPresets) ?? [];
}
export function isSetupPresets(value: unknown): value is SetupPreset[] {
  return (
    Array.isArray(value) &&
    value.length <= 40 &&
    new Set(value.map((item) => (isRecord(item) ? item.id : null))).size === value.length &&
    value.every(
      (item) =>
        isRecord(item) &&
        typeof item.id === 'string' &&
        item.id.length <= 128 &&
        typeof item.name === 'string' &&
        item.name.trim().length > 0 &&
        item.name.length <= 60 &&
        typeof item.gameId === 'string' &&
        item.gameId.length <= 128 &&
        isRecord(item.options) &&
        isDraftValue(item.options),
    )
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
export function savePresets(items: SetupPreset[], removed?: string): boolean {
  if (!isSetupPresets(items)) return false;
  if (
    removed &&
    import.meta.env.MODE === 'mobile' &&
    !writePreference(removedPresetsKey, [...readRemovedPresets(), removed])
  )
    return false;
  return writePreference(key, items);
}
