import { afterEach, expect, it, vi } from 'vitest';

afterEach(() => {
  vi.restoreAllMocks();
  vi.doUnmock('../../src/lib/i18n/locales/en.json');
  vi.resetModules();
});

it('keeps the language selectable when a device has no localized language name', async () => {
  vi.spyOn(Intl.DisplayNames.prototype, 'of').mockReturnValue(undefined);
  const { locales } = await import('#lib/i18n/catalog');
  expect(locales).toContainEqual({ code: 'en', name: 'En' });
});

it('supports missing numeric arguments but reports missing or unsupported native messages', async () => {
  // A translation contributor can supply additional ICU messages unsupported by the offline runtime.
  vi.doMock('../../src/lib/i18n/locales/en.json', () => ({
    default: {
      date: { defaultMessage: 'Played on {day, date}' },
      summary: { defaultMessage: '{count, plural, other {Games: #}}' },
      score: { defaultMessage: 'Score {points, number}' },
    },
  }));
  const { translate } = await import('#lib/i18n/index');
  expect(translate('score')).toBe('Score ');
  expect(translate('summary', { count: 1 })).toBe('Games: 1');
  expect(() => translate('unknown')).toThrow('Missing translation: unknown');
  expect(() => translate('date', { day: new Date(0) })).toThrow('Unsupported score message: date');
});
