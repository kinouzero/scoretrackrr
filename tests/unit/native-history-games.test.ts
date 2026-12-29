import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { openSession, addPlayers } from '../fixtures/native';

beforeEach(() => {
  vi.stubGlobal('Intl', undefined);
});
afterEach(() => {
  vi.unstubAllGlobals();
});

function game(gameId: string, values: Record<string, string> = {}) {
  const call = openSession();
  const members = addPlayers(call, ['Alice', 'Bob', 'Céline']);
  const { id } = call('create', { gameId, members, values }).view.match;
  return {
    play: (action: string, values: Record<string, string> = {}) =>
      call('score', { id, action, values }),
    label: (lang = 'en', index = 0): string =>
      call('match', { id, lang }).view.match.history.entries[index].label,
  };
}

it('distinguishes dice kept from the same roll and a lost turn', () => {
  const roll = { d1: '1', d2: '5', d3: '2', d4: '3', d5: '4', d6: '2' };
  const first = game('5000-10000');
  first.play('roll', { ...roll, keep0: 'true' });
  expect(first.label()).toContain('keeps 1 (+100)');
  first.play('bank');
  expect(first.label()).toBe('Alice banks 100 points');
  const second = game('5000-10000', { target10000: 'true' });
  second.play('roll', { ...roll, keep1: 'true' });
  expect(second.label()).toContain('keeps 5 (+50)');
  expect(second.label('fr')).toContain('garde 5 (+50)');
  second.play('roll', { d1: '2', d2: '3', d3: '4', d4: '6', d5: '6' });
  expect(second.label()).toContain('turn lost');
  expect(second.label('fr')).toContain('tour perdu');
});

it('shows only recorded Skull King captures, including expansions', () => {
  const { play, label } = game('skull-king', { expansion: 'true' });
  play('bids', { p0: '0', p1: '0', p2: '0' });
  play('result', { won: '1', c14: '1', sevens: '2' });
  expect(label()).toContain('1 trick won · Colored 14s captured × 1 · Captured 7s (−5) × 2');
  expect(label('fr')).toContain('1 pli remporté · 14 de couleur capturés × 1');
  expect(label('fr')).toContain('7 capturés (−5) × 2 · -10 pts');
  play('result', { won: '0' });
  expect(label()).toBe('Round 1 · Bob: 0 tricks won · +10 pts');
});

it('distinguishes a Flip 7 bust from a hand with a single zero', () => {
  const { play, label } = game('flip-7');
  play('hand', { card0: 'true' });
  expect(label()).toBe('Round 1 · Alice: 0 points');
  play('bust');
  expect(label()).toContain('Bust · 0 points');
  expect(label('fr')).toContain('Bust · 0 point');
});

it('pluralizes bullheads by player in each language', () => {
  const { play, label } = game('6-qui-prend');
  play('penalties', { p0: '0', p1: '2', p2: '1' });
  expect(label()).toMatch(/1 bullhead$/);
  expect(label('fr')).toMatch(/1 tête de bœuf$/);
  expect(label('en', 1)).toContain('2 bullheads');
  expect(label('fr', 1)).toContain('2 têtes de bœuf');
});

it('localizes positive and negative Tarot half points when reopening a score', () => {
  const { play, label } = game('tarot');
  play('score', { cardPoints: '46', half: 'true' });
  expect(label('fr')).toContain('Alice -69 · Bob 34,5 · Céline 34,5');
  expect(label()).toContain('Alice -69 · Bob 34.5 · Céline 34.5');
  play('score', { cardPoints: '56', half: 'true' });
  expect(label('fr')).toContain('Alice 51 · Bob -25,5 · Céline -25,5');
});
