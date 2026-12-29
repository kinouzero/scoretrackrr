import { describe, expect, it } from 'vitest';
import type { EngineState } from '#lib/domain/engine/types';
import { createX01Game, x01Version } from '#lib/domain/games/darts';
import { dartsFeedback } from '#lib/domain/games/darts-feedback';
import { createGame } from '#lib/domain/games/engine';
import { farkleVersion } from '#lib/domain/games/farkle';
import { four21Version } from '#lib/domain/games/four21';
import { createSkullKingGame, skullKingVersion } from '#lib/domain/games/skull-king';
import { timerClock, timesUpVersion } from '#lib/domain/games/times-up';

const config = { mode: 'individual' as const, ownerIds: ['alice', 'bob'] };
const score = (ownerId: string, values: Record<string, number>) => ({
  type: 'record' as const,
  ownerId,
  values,
});
function play(
  game: ReturnType<typeof createGame>,
  state: EngineState,
  ownerId: string,
  values: Record<string, number>,
) {
  return game
    .decide(state, score(ownerId, values), config)
    .reduce((s, e) => game.evolve(s, e, config), state);
}

it('charges only two tokens when a 421 beats a 2-2-1 during the charge phase', () => {
  const game = createGame(four21Version(''));
  const first = play(game, game.initialState(config), 'alice', { d1: 4, d2: 2, d3: 1, throws: 1 });
  const next = play(game, first, 'bob', { d1: 2, d2: 2, d3: 1, throws: 1 });
  expect(next).toMatchObject({ pot: 19, totals: { alice: 0, bob: 2 }, starter: 1, hands: [] });
});

it('requires a zero selection on a Farkle bust and passes the dice without scoring', () => {
  const game = createGame(farkleVersion(5000, 0, ''));
  const state = game.initialState(config);
  const roll = { kind: 0, d1: 2, d2: 2, d3: 3, d4: 4, d5: 6, d6: 6 };
  expect(() => play(game, state, 'alice', { ...roll, keep: 1 })).toThrow('invalid_command');
  expect(play(game, state, 'alice', { ...roll, keep: 0 })).toMatchObject({
    turn: 1,
    running: 0,
    remaining: 6,
    totals: { alice: 0, bob: 0 },
  });
});

it('does not pause a Time’s Up clock before the team starts playing', () => {
  const game = createGame(timesUpVersion(''));
  const teams = { ...config, mode: 'teams' as const };
  const state = game.initialState(teams);
  const turn = { turn: 0, ...timerClock(Date.UTC(2026, 1, 7)) };
  expect(() => game.validateAction(state, score('alice', { ...turn, kind: 1 }), teams)).toThrow(
    'invalid_command',
  );
  expect(game.validateAction(state, score('alice', { ...turn, kind: 0 }), teams)).toEqual(
    score('alice', { ...turn, kind: 0 }),
  );
});

it('awards a ton for a visit completed by total without inventing the remaining darts', () => {
  const game = createX01Game(x01Version(301, true, '').definition);
  const dart = { sector: 20, multiplier: 3 };
  const before = game.inspect(play(game, game.initialState(config), 'alice', dart), config);
  const action = score('alice', { total: 40, checkout: 0 });
  const [event] = game.decide(before, action, config);
  expect(() => game.evolve(before, { ...event!, gameId: '421' }, config)).toThrow('invalid_event');
  const after = game.inspect(game.evolve(before, event!, config), config);
  expect(after.totals.alice).toBe(201);
  expect(
    dartsFeedback(
      before,
      after,
      'alice',
      { darts: [dart], visitMarks: 0 },
      undefined,
      false,
      false,
    ),
  ).toMatchObject({ darts: [dart], outcome: 'hit', award: 'lowTon' });
});

describe('Skull King duel replay', () => {
  const game = createSkullKingGame(skullKingVersion('').definition);
  const initial = game.inspect(game.initialState(config), config);
  const result = { kind: 1, won: 1, king: 0, pirates: 0, b14: 0, c14: 0, mermaids: 0 };

  it('rejects saves with an invalid round or a bid above the hand size', () => {
    const invalidRound = { ...initial, round: 0 };
    const invalidBid = {
      ...initial,
      entries: { ...initial.entries, alice: { ...initial.entries.alice!, bid: 2 } },
    };
    expect(() => game.inspect(invalidRound, config)).toThrow('invalid_state');
    expect(() => game.inspect(invalidBid, config)).toThrow('invalid_state');
  });

  it('rejects conflicting captures across players on entry and replay', () => {
    const both = (state: EngineState, values: Record<string, number>) =>
      config.ownerIds.reduce((s, id) => play(game, s, id, values), state);
    const bids = both(initial, { round: 1, kind: 0, bid: 0 });
    const complete = both(bids, { ...result, round: 1, won: 0 });
    const next = { round: 1, nextRound: 1 };
    expect(() => play(game, complete, 'bob', next)).toThrow('invalid_command');
    let state = both(play(game, complete, 'alice', next), { round: 2, kind: 0, bid: 1 });
    state = play(game, state, 'alice', { ...result, round: 2, king: 1 });
    expect(() => play(game, state, 'bob', { ...result, round: 2, pirates: 1 })).toThrow(
      'invalid_command',
    );
    const valid = game.inspect(play(game, state, 'bob', { ...result, round: 2 }), config);
    expect(valid.totals).toEqual({ alice: 70, bob: 30 });
    const damaged = {
      ...valid,
      entries: { ...valid.entries, bob: { ...valid.entries.bob!, pirates: 1 } },
    };
    expect(() => game.inspect(damaged, config)).toThrow('invalid_state');
  });
});
