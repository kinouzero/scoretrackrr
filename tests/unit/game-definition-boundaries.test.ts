import { describe, expect, it } from 'vitest';
import { builderDefinition, readBuilder } from '#lib/domain/games/builder';
import { counterDefinition } from '#lib/domain/games/counter';
import { decodeGameTransfer } from '#lib/domain/games/transfer';

const settings = { minimum: 0, maximum: 10, initialScore: 0, direction: 'highest' as const };
const gameId = 'custom-example';
const rules = counterDefinition(gameId, 'one', settings);

describe('counter to builder conversion', () => {
  it('preserves a manual finish and the implicit weight of a counter', () => {
    const config = { ...settings, fields: [{ id: 'points', minimum: 0, maximum: 10, weight: 1 }] };
    expect(readBuilder(rules)).toEqual(config);
    const rebuilt = builderDefinition(gameId, 'two', config);
    expect(rebuilt.objective).toEqual({ direction: 'highest' });
    expect(readBuilder(rebuilt)).toEqual(config);
  });

  it('rejects unsupported formulas and duplicate fields instead of silently changing scores', () => {
    const input = { op: 'input', field: 'points' } as const;
    const constant = { op: 'constant', value: 1 } as const;
    for (const score of [
      constant,
      { op: 'add', left: input, right: input },
      {
        op: 'add',
        left: input,
        right: {
          op: 'if',
          condition: { op: 'gte', left: input, right: constant },
          then: constant,
          else: constant,
        },
      },
    ] as const)
      expect(() => readBuilder({ ...rules, score })).toThrow('invalid_rules');
  });

  it('requires an integer input per declared field, with no extras', () => {
    const points = rules.fields[0]!;
    const extra = { ...points, id: 'unscored' };
    for (const fields of [[points, extra], [extra], [{ ...points, integer: false }]])
      expect(() => readBuilder({ ...rules, fields })).toThrow('invalid_rules');
  });
});

describe('definition identity in portable rules', () => {
  const transfer = {
    format: 'scoretrackrr-game',
    formatVersion: 1,
    schemaVersion: 1,
    name: 'Counter',
    gameId,
    rulesetVersion: 'one',
    definition: rules,
  };
  it('requires the envelope and the enclosed definition to identify the same game and version', () => {
    expect(decodeGameTransfer(JSON.stringify(transfer))).toEqual(transfer);
    for (const patch of [{ gameId: 'custom-different' }, { rulesetVersion: 'two' }])
      expect(() => decodeGameTransfer(JSON.stringify({ ...transfer, ...patch }))).toThrow(
        'invalid_rules',
      );
  });
  it('rejects a matching but unregistered identifier outside the custom namespace', () => {
    const definition = counterDefinition('unregistered', 'one', settings);
    const data = { ...transfer, gameId: definition.id, definition };
    expect(() => decodeGameTransfer(JSON.stringify(data))).toThrow('invalid_rules');
  });
});
