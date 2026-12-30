import { expect, it } from 'vitest';
import {
  createScoreSheetGame,
  scoreSheetVersion,
  scrabbleScorer,
  skyjoPoints,
  tarotPoints,
  qwixxPoints,
  cleverPoints,
  wondersScience,
} from '#lib/domain/games/score-sheets';

it.each([
  ['belote', 'teams', 'individual'],
  ['azul', 'individual', 'teams'],
] as const)('advertises only the supported mode for %s', (id, mode, invalid) => {
  const game = createScoreSheetGame(id, scoreSheetVersion(id, '').definition);
  expect(game.supportedModes).toEqual([mode]);
  const ownerIds = ['alice', 'bob'];
  expect(game.initialState({ mode, ownerIds }).eventCount).toBe(0);
  expect(() => game.validateConfig({ mode: invalid, ownerIds })).toThrow('invalid_config');
  expect(() => game.initialState({ mode: invalid, ownerIds })).toThrow('invalid_config');
});

it('rejects unusable owner IDs before starting a score sheet', () => {
  const game = createScoreSheetGame('cabo', scoreSheetVersion('cabo', '').definition);
  const config = { mode: 'individual' as const, ownerIds: ['alice', 'constructor'] };
  expect(() => game.initialState(config)).toThrow('invalid_config');
  expect(() => game.validateConfig(config)).toThrow('invalid_config');
});

it('requires valid secondary scores for exactly the owners of a finished Azul sheet', () => {
  const game = createScoreSheetGame('azul', scoreSheetVersion('azul', '').definition);
  const config = { mode: 'individual' as const, ownerIds: ['alice', 'bob'] };
  const finished = {
    totals: { alice: 14, bob: 14 },
    eventCount: 1,
    status: 'finished' as const,
    winnerIds: ['alice'],
  };
  expect(() => game.getView(finished, config)).toThrow('invalid_state');
  for (const tieBreak of [
    null,
    3,
    [],
    { alice: 2 },
    { alice: 2, other: 1 },
    { alice: 6, bob: 0 },
    { alice: 1, bob: -1 },
  ]) {
    const invalid = { ...finished, tieBreak };
    expect(() => game.getView(invalid, config)).toThrow('invalid_state');
  }
});

it('calculates the closing penalty only on positive scores without a strict lead', () => {
  expect(skyjoPoints(12, 12, true)).toBe(24);
  expect(skyjoPoints(12, 13, true)).toBe(12);
  expect(skyjoPoints(-2, -4, true)).toBe(-2);
});

it('distributes signed Tarot contracts across the taker, partner and defenders', () => {
  expect(tarotPoints(5, 0, 3, 43, 2, 2, 10)).toEqual([128, -64, -64, 64, -64]);
  expect(tarotPoints(3, 1, -1, 50, 1, 4, 0)).toEqual([104, -208, 104]);
});

it('scores endgame categories, matching science sets and foxes', () => {
  expect(wondersScience([3, 2, 1])).toBe(21);
  expect(qwixxPoints([3, 4, 2, 1], 2)).toBe(10);
  expect(cleverPoints([10, 2, 3, 4, 6], 3)).toBe(31);
});

it('replays a complete threshold round before declaring the lowest total winner', () => {
  const game = createScoreSheetGame('skyjo', scoreSheetVersion('skyjo', '').definition);
  const config = { mode: 'individual' as const, ownerIds: ['alice', 'bob'] };
  const initial = game.initialState(config);
  const action = {
    type: 'record' as const,
    ownerId: 'alice',
    values: { round: 1, end: 0, p0: 101, p1: 8 },
  };
  expect(() => game.decide(initial, { ...action, ownerId: 'bob' }, config)).toThrow(
    'invalid_command',
  );
  expect(() =>
    game.decide(initial, { ...action, values: { ...action.values, round: 2 } }, config),
  ).toThrow('invalid_command');
  expect(() =>
    game.decide(initial, { ...action, values: { round: 1, end: 0, p0: 101 } }, config),
  ).toThrow('invalid_command');
  const [event] = game.decide(initial, action, config);
  expect(game.evolve(initial, event!, config)).toMatchObject({
    status: 'finished',
    totals: { alice: 101, bob: 8 },
    winnerIds: ['bob'],
  });
});

it('identifies Scrabble passes from turn order and honors older manually credited words', () => {
  const order = ['cara', 'alice', 'bob'];
  const pass = { round: 5, p0: 0, p1: 0, p2: 0 };
  expect(scrabbleScorer(order, pass)).toBe(1);
  expect(scrabbleScorer(order, { ...pass, p2: 18 })).toBe(2);
});

it('rejects invalid CABO reset masks and commands outside each sheet’s scoring contract', () => {
  const config = { mode: 'individual' as const, ownerIds: ['alice', 'bob'] };
  const make = (id: Parameters<typeof scoreSheetVersion>[0]) =>
    createScoreSheetGame(id, scoreSheetVersion(id, '').definition);
  const cabo = make('cabo');
  for (const resets of [null, -1, 4, 1.5]) {
    const state = { ...cabo.initialState(config), resets };
    expect(() => cabo.inspect(state, config)).toThrow('invalid_state');
  }
  for (const [id, values] of [
    ['punto', { p0: 1, p1: 1 }],
    ['punto', { p0: 1, p1: 0, end: 1 }],
    ['snooker', { p0: 0, p1: 1, s0: 61, s1: 12, conceded: -1 }],
    ['azul', { p0: 30, p1: 30, t0: 1, t1: 6 }],
    ['ticket-to-ride', { p0: 30, p1: 30, t0: 1, t1: 1, l0: 0 }],
    ['poker', { p0: -10, p1: 0 }],
    ['poker', { p0: -1_000_000_000, p1: -1 }],
    ['poker', { p0: 0, p1: 0, end: 1 }],
  ] as const) {
    const game = make(id);
    expect(() =>
      game.decide(
        game.initialState(config),
        {
          type: 'record',
          ownerId: 'alice',
          values: { round: 1, end: 0, ...values },
        },
        config,
      ),
    ).toThrow('invalid_command');
  }
});
