import { openDatabase } from '../fixtures/database';
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  defaultFeedback,
  feedbackSettings,
  restoreFeedback,
} from '#lib/application/darts-preferences';
import { checkoutLight, impactLights, readyLight } from '#lib/application/granboard/feedback';
import {
  isDraftValue,
  readPreference,
  removePreference,
  writePreference,
  type PreferenceStorage,
} from '#lib/application/local-preferences';
import { readPresets, savePresets, type SetupPreset } from '#lib/application/setup-presets';
import { loadLocalDemo, demoMatchIds } from '#lib/development/demo';

function memory() {
  const data = new Map<string, string>();
  const storage: PreferenceStorage = {
    getItem: (key) => data.get(key) ?? null,
    setItem: (key, value) => data.set(key, value),
    removeItem: (key) => data.delete(key),
  };
  return storage;
}

afterEach(() => {
  vi.unstubAllGlobals();
  restoreFeedback(null);
});

describe('device preferences', () => {
  const isFlag = (value: unknown): value is boolean => typeof value === 'boolean';

  it('only broadcasts committed preferences in the current window', () => {
    const preference = vi.fn();
    const events = new EventTarget();
    const session = memory();
    events.addEventListener('scoretrackrr:preference', preference);
    vi.stubGlobal('localStorage', memory());
    vi.stubGlobal('window', events);
    expect(writePreference('sound', false)).toBe(true);
    expect(readPreference('sound', isFlag)).toBe(false);
    expect(writePreference('sound', true, session)).toBe(true);
    expect(readPreference('sound', isFlag, session)).toBe(true);
    removePreference('sound', session);
    expect(readPreference('sound', isFlag, session)).toBeUndefined();
    writePreference('scoretrackrr.entry.101', { points: '42' });
    removePreference('scoretrackrr.entry.101');
    expect(preference).toHaveBeenCalledTimes(1);
    removePreference('sound');
    expect(readPreference('sound', isFlag)).toBeUndefined();
    expect(preference).toHaveBeenCalledTimes(2);
  });

  it('rejects bad storage without losing the previous value', () => {
    const storage = memory();
    storage.setItem('test', 'true');
    expect(writePreference('test', 'x'.repeat(100_000), storage)).toBe(false);
    expect(writePreference('test', BigInt(1), storage)).toBe(false);
    expect(readPreference('test', isFlag, storage)).toBe(true);
    for (const raw of ['false'.padEnd(100_001), 'null', '[]', 'not JSON']) {
      storage.setItem('test', raw);
      expect(readPreference('test', isFlag, storage)).toBeUndefined();
    }
    vi.stubGlobal('localStorage', undefined);
    expect(writePreference('test', false)).toBe(false);
    expect(() => removePreference('test')).not.toThrow();
    expect(readPreference('test', isFlag)).toBeUndefined();
  });

  it('keeps bounded, JSON-safe draft data and rejects excessive nesting', () => {
    expect(isDraftValue({ hits: [true, null, 1_000_000, 'A'.repeat(256)] })).toBe(true);
    expect(isDraftValue([[[[[0]]]]])).toBe(true);
    expect(isDraftValue([[[[[[0]]]]]])).toBe(false);
    for (const value of [Infinity, NaN, -1_000_001, 'a'.repeat(257), Array(65).fill(0)]) {
      expect(isDraftValue({ nested: value })).toBe(false);
    }
  });

  it('migrates only legacy Cricket presets and leaves the saved list intact after a bad edit', () => {
    vi.stubGlobal('localStorage', memory());
    const list: SetupPreset[] = [
      { id: '1', name: 'Cricket', gameId: 'darts', options: { versionId: 'cricket-points' } },
      { id: '2', name: 'X01', gameId: 'darts', options: { versionId: 'x01-301' } },
      { id: '3', name: 'Club', gameId: 'darts', options: {} },
      { id: '4', name: 'Solo', gameId: 'petanque', options: { target: 13 } },
    ];
    expect(readPresets()).toEqual([]);
    expect(savePresets(list)).toBe(true);
    expect(savePresets([...list, list[0]!])).toBe(false);
    expect(readPresets()).toEqual([{ ...list[0], gameId: 'cricket' }, ...list.slice(1)]);
    expect(list[0]!.gameId).toBe('darts');
  });
});

describe('restored GranBoard feedback', () => {
  it.each(['green', 'yellow', 'violet'])('honors the %s palette', (color) => {
    const settings = { color, sound: 'classic', celebrations: false, changeSound: true };
    restoreFeedback(JSON.stringify(settings));
    expect(feedbackSettings()).toEqual(settings);
    const frames = impactLights({ sector: 25, multiplier: 1 }, 'close');
    expect(frames).toEqual([readyLight(), checkoutLight(25), readyLight()]);
    expect(frames[0]).not.toEqual(frames[1]);
    expect(new Set(frames[1])).toEqual(new Set([color === 'yellow' ? 4 : 3]));
    const pulses = impactLights({ sector: 20, multiplier: 3 }, 'hit');
    expect(pulses.map((frame) => frame[0])).toEqual([frames[0]![0], 0, frames[1]![0], 0, 1, 0]);
  });

  it.each([
    'null',
    '{',
    ' '.repeat(100_001),
    ...[{ color: 'other' }, { sound: 5 }, { celebrations: 'false' }, { changeSound: 1 }].map(
      (bad) => JSON.stringify({ ...defaultFeedback, ...bad }),
    ),
  ])('restores defaults after invalid settings %#', (bad) => {
    restoreFeedback(JSON.stringify({ ...defaultFeedback, color: 'violet' }));
    restoreFeedback(bad);
    expect(feedbackSettings()).toEqual(defaultFeedback);
  });
});

it('makes the developer demo available in a newly opened default library', async () => {
  const db = openDatabase('scoretrackrr');
  await loadLocalDemo();
  expect(new Set(await db.matches.toCollection().primaryKeys())).toEqual(new Set(demoMatchIds));
});
