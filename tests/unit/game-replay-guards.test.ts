import { describe, expect, it } from 'vitest';
import type { EngineState } from '#lib/domain/engine/types';
import { cricketVersion } from '#lib/domain/games/cricket';
import { x01Version } from '#lib/domain/games/darts';
import { createGame } from '#lib/domain/games/engine';
import { farkleVersion } from '#lib/domain/games/farkle';
import { createFlip7Game, flip7Version } from '#lib/domain/games/flip7';
import { four21Version } from '#lib/domain/games/four21';
import { molkkyVersion } from '#lib/domain/games/molkky';
import { createScoreSheetGame, scoreSheetVersion } from '#lib/domain/games/score-sheets';
import { skullKingVersion } from '#lib/domain/games/skull-king';
import {
  configuredYamsVersion,
  createYamsGame,
  defaultYamsOptions,
  yamsPossibleScores,
} from '#lib/domain/games/yams';

const config = { mode: 'individual' as const, ownerIds: ['alice', 'bob'] };
const threePlayers = { ...config, ownerIds: ['alice', 'bob', 'cara'] };
const match = { legsToWin: 3, startingRule: 'alternate', firstStarterId: 'alice' };
const x01 = x01Version(301, true, '');

describe('saved match consistency', () => {
  it.each([
    { version: x01 },
    { version: x01, options: match },
    { version: cricketVersion(true, '') },
    { version: farkleVersion(5000, 0, '') },
    { version: flip7Version(''), players: threePlayers },
    { version: four21Version('') },
    { version: molkkyVersion('') },
    { version: skullKingVersion('') },
  ])('rejects premature victory in $version.id (#$#)', ({ version, players = config, options }) => {
    const game = createGame(version, options);
    const initial = game.initialState(players);
    expect(game.isFinished(initial, players)).toBe(false);
    expect(() =>
      game.getView({ ...initial, status: 'finished', winnerIds: ['alice'] }, players),
    ).toThrow('invalid_state');
  });

  it('validates match participants independently of the leg state', () => {
    const game = createGame(x01, match);
    const initial = game.initialState(config);
    const patches: Array<Partial<EngineState> & { starterId?: string }> = [
      { starterId: 'unknown' },
      { totals: { alice: 301 } },
      { totals: { alice: 301, unknown: 301 } },
      { status: 'finished', winnerIds: ['unknown'] },
    ];
    for (const patch of patches)
      expect(() => game.getView({ ...initial, ...patch }, config)).toThrow('invalid_state');
    expect(() => game.getView(null as unknown as EngineState, config)).toThrow('invalid_state');
  });

  it('checks whose hand was saved first in a 421 round', () => {
    const game = createGame(four21Version(''));
    const initial = game.initialState(config);
    const state = { ...initial, hands: [{ ownerId: 'bob', dice: [4, 2, 1], throws: 1 }] };
    expect(() => game.getView(state, config)).toThrow('invalid_state');
  });

  it('requires the published Flip 7 rules and a positive round number', () => {
    const rules = flip7Version('').definition;
    expect(() => createFlip7Game({ ...rules, target: 1 })).toThrow('invalid_rules');
    const game = createFlip7Game(rules);
    const invalid = { ...game.initialState(threePlayers), round: 0 };
    expect(() => game.getView(invalid, threePlayers)).toThrow('invalid_state');
  });

  it('does not mix score sheet definitions, participant modes or saved state fields', () => {
    expect(() => createScoreSheetGame('skyjo', scoreSheetVersion('qwixx', '').definition)).toThrow(
      'invalid_rules',
    );
    const game = createGame(scoreSheetVersion('skyjo', ''));
    expect(() => game.validateConfig({ ...config, mode: 'teams' })).toThrow('invalid_config');
    const state = { ...game.initialState(config), round: 1 };
    expect(() => game.getView(state, config)).toThrow('invalid_state');
  });
});

describe('Yams score entry and replay', () => {
  const game = createYamsGame(configuredYamsVersion(defaultYamsOptions, '').definition);
  const state = game.initialState(config);
  const score = { type: 'record' as const, ownerId: 'alice', values: { category: 0, points: 3 } };

  it.each([-1, 1.5, 13])('rejects category %s before suggesting scores', (category) => {
    expect(() => yamsPossibleScores(category)).toThrow('invalid_command');
  });

  it('checks the roster and the thirteen cells in each saved row', () => {
    expect(() => game.scoreRoll(state, 'unknown', 0, [1, 1, 1, 1, 1], config)).toThrow(
      'invalid_command',
    );
    const grid = game.getGrid(state, config);
    for (const patch of [
      {},
      { ...grid, alice: [null] },
      { ...grid, alice: [6, ...grid.alice!.slice(1)] },
    ]) {
      const damaged = { ...state, grid: patch };
      expect(() => game.getView(damaged, config)).toThrow('invalid_state');
    }
  });

  it('accepts a manual score but rejects an incomplete roll and a foreign ruleset', () => {
    expect(game.isFinished(state, config)).toBe(false);
    expect(game.validateAction(state, score, config)).toEqual(score);
    expect(() =>
      game.validateAction(state, { ...score, values: { ...score.values, d1: 1 } }, config),
    ).toThrow('invalid_command');
    const [event] = game.decide(state, score, config);
    expect(() => game.evolve(state, { ...event!, rulesetVersion: 'other' }, config)).toThrow(
      'invalid_event',
    );
    expect(game.getActiveOwner(game.evolve(state, event!, config), config)).toBe('bob');
  });
});
