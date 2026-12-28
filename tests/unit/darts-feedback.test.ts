import { expect, test } from 'vitest';
import { visitAward, dartsFeedback } from '#lib/domain/games/darts-feedback';
import { impactLights } from '#lib/application/granboard/feedback';

const triple = (sector: number) => ({ sector, multiplier: 3 });
const bull = { sector: 25, multiplier: 1 };
const black = { sector: 25, multiplier: 2 };

test.each([
  [99, undefined],
  [100, 'lowTon'],
  [150, 'lowTon'],
  [151, 'highTon'],
  [179, 'highTon'],
  [180, 'ton80'],
] as const)('classifies a visit total of %i without inventing thrown darts', (points, award) => {
  expect(visitAward([], points)).toBe(award);
});

test('specific combinations beat totals, and Cricket needs nine new marks for White Horse', () => {
  expect(visitAward([20, 20, 20].map(triple), 180)).toBe('ton80');
  expect(visitAward([19, 19, 19].map(triple), 171)).toBe('threeInABed');
  expect(visitAward([black, black, black], 150)).toBe('threeInTheBlack');
  expect(visitAward([black, bull, black], 125)).toBe('hatTrick');
  expect(visitAward([black, black], 100)).toBe('lowTon');
  expect(visitAward([20, 19, 18].map(triple), 0, 9)).toBe('whiteHorse');
  expect(visitAward([20, 19, 18].map(triple), 158, 8)).toBeUndefined();
  expect(visitAward([20, 20, 20].map(triple), 180, 3)).toBe('threeInABed');
});

test('bust, leg and match outcomes override a potential award', () => {
  const before = {
    status: 'in_progress',
    winnerIds: [],
    eventCount: 2,
    totals: { a: 60 },
    turn: 0,
    dartsUsed: 2,
    visitStart: 180,
    bust: false,
  } as const;
  const visit = { darts: [triple(20), triple(20)], visitMarks: 0 };
  const after = { ...before, dartsUsed: 0, totals: { a: 0 } };
  const finished = { ...after, status: 'finished' as const };
  for (const [result, won, outcome] of [
    [{ ...after, bust: true }, false, 'bust'],
    [finished, false, 'legWin'],
    [finished, true, 'win'],
  ] as const) {
    expect(dartsFeedback(before, result, 'a', visit, triple(20), won, false)).toMatchObject({
      outcome,
      award: undefined,
    });
  }
});

test.each([
  'lowTon',
  'highTon',
  'ton80',
  'hatTrick',
  'threeInTheBlack',
  'threeInABed',
  'whiteHorse',
] as const)('%s uses mirrored sector frames that end dark', (award) => {
  const frames = impactLights(bull, award);
  expect(frames[0]![2]).toBeGreaterThan(0);
  expect(frames.some((frame) => frame[19])).toBe(true);
  for (const frame of frames) {
    expect(frame).toHaveLength(20);
    expect(frame.every((color) => color <= 7)).toBe(true);
    expect(frame[5]).toBe(frame[10]);
  }
  expect(frames.at(-1)!.some(Boolean)).toBe(false);
});
