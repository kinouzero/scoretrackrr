import { EngineError, type EngineConfig } from '../engine/types';
import { copyBoundedJson, immutable } from '../engine/validation';
import type { GameVersionRecord } from '../records';
import {
  isTableSheet,
  tableResult,
  tableSheets,
  tieBreakBounds,
  type SheetState,
} from './table-sheets';
import { recordedGame } from './recorded';

export const scoreSheets = {
  skyjo: { name: 'Skyjo', max: 8, min: 2, target: 100, lowest: true },
  belote: { name: 'Belote / Coinche', max: 2, min: 2, teams: true },
  tarot: { name: 'Tarot', max: 5, min: 3 },
  rummy: { name: 'Rami', max: 6, min: 2 },
  uno: { name: 'UNO / UNO Flip', max: 10, min: 2, target: 500 },
  scrabble: { name: 'Scrabble', max: 4, min: 2 },
  'seven-wonders': { name: '7 Wonders', max: 7, min: 3, final: true },
  qwixx: { name: 'Qwixx', max: 5, min: 2, final: true },
  clever: { name: 'Très Futé !', max: 4, min: 1, final: true },
  dominoes: { name: 'Dominos', max: 4, min: 2 },
  ...tableSheets,
} satisfies Record<
  string,
  {
    name: string;
    max: number;
    min: number;
    target?: number;
    lowest?: boolean;
    teams?: boolean;
    final?: boolean;
  }
>;

export type ScoreSheetId = keyof typeof scoreSheets;
export function isScoreSheet(id: string): id is ScoreSheetId {
  return Object.hasOwn(scoreSheets, id);
}
export function scoreSheetSpec(id: ScoreSheetId): {
  name: string;
  min: number;
  max: number;
  target?: number;
  lowest?: boolean;
  teams?: boolean;
  final?: boolean;
} {
  return scoreSheets[id];
}

export function scoreSheetVersion(id: ScoreSheetId, publishedAt: string): GameVersionRecord {
  return {
    id: `${id}-score-sheet-v1`,
    gameId: id,
    rulesetVersion: 'score-sheet-v1',
    schemaVersion: 1,
    name: scoreSheets[id].name,
    publishedAt,
    definition: {
      schemaVersion: 1,
      id,
      rulesetVersion: 'score-sheet-v1',
      engine: 'score-sheet',
      supportedModes: [scoreSheetSpec(id).teams ? 'teams' : 'individual'],
    },
  };
}

// Older sheets let players score out of order. A pass has no nonzero slot to identify the player.
export function scrabbleScorer(
  ownerIds: readonly string[],
  values: Readonly<Record<string, number>>,
) {
  const scorer = ownerIds.findIndex((_, i) => values[`p${i}`] !== 0);
  return scorer < 0 ? (values.round! - 1) % ownerIds.length : scorer;
}

export function skyjoPoints(points: number, lowest: number, closed: boolean) {
  return closed && points > 0 && points >= lowest ? points * 2 : points;
}

export function wondersScience(symbols: readonly number[]) {
  return symbols.reduce((score, count) => score + count ** 2, 0) + 7 * Math.min(...symbols);
}

export function qwixxPoints(rows: readonly number[], penalties: number) {
  return rows.reduce((total, marks) => total + (marks * (marks + 1)) / 2, 0) - penalties * 5;
}

export function cleverPoints(zones: readonly number[], foxes: number) {
  return zones.reduce((total, score) => total + score, 0) + foxes * Math.min(...zones);
}

export function tarotPoints(
  players: number,
  taker: number,
  partner: number,
  cardPoints: number,
  bouts: number,
  multiplier: number,
  bonuses: number,
) {
  const difference = cardPoints - [56, 51, 41, 36][bouts]!;
  const hand = (difference < 0 ? -1 : 1) * (25 + Math.abs(difference)) * multiplier + bonuses;
  return Array.from({ length: players }, (_, index) =>
    index === taker ? hand * (partner >= 0 ? 2 : players - 1) : index === partner ? hand : -hand,
  );
}

export function createScoreSheetGame(id: ScoreSheetId, input: unknown) {
  const version = scoreSheetVersion(id, '');
  if (JSON.stringify(copyBoundedJson(input)) !== JSON.stringify(version.definition))
    throw new EngineError('invalid_rules');
  const spec = scoreSheetSpec(id);
  const definition = immutable(version.definition) as typeof version.definition & {
    schemaVersion: 1;
    supportedModes: readonly ('teams' | 'individual')[];
  };
  // recordedGame has already checked the IDs and minimum player count.
  function checkSheet(config: EngineConfig) {
    if (config.mode !== definition.supportedModes[0] || config.ownerIds.length > spec.max)
      throw new EngineError('invalid_config');
  }
  const engine = recordedGame<SheetState>({
    id,
    rulesetVersion: version.rulesetVersion,
    lowest: spec.lowest,
    tieBreak: (state) => state.tieBreak,
    minimumOwners: spec.min,
    initial(config) {
      return {
        ...(id === 'cabo' ? { resets: 0 } : {}),
        totals: Object.fromEntries(config.ownerIds.map((id) => [id, 0])),
        eventCount: 0,
        status: 'in_progress',
        winnerIds: [],
      };
    },
    check(state, config) {
      checkSheet(config);
      const bounds = state.status === 'finished' && tieBreakBounds.get(id);
      if (Object.keys(state).length !== 4 + Number(id === 'cabo') + Number(!!bounds))
        throw new EngineError('invalid_state');
      if (
        id === 'cabo' &&
        (!Number.isInteger(state.resets) ||
          state.resets! < 0 ||
          state.resets! >= 2 ** config.ownerIds.length)
      )
        throw new EngineError('invalid_state');
      if (bounds) {
        const tie = state.tieBreak;
        if (
          !tie ||
          typeof tie !== 'object' ||
          Array.isArray(tie) ||
          Object.keys(tie).length !== config.ownerIds.length ||
          config.ownerIds.some(
            (owner) =>
              !Number.isInteger(tie[owner]) || tie[owner]! < bounds[0] || tie[owner]! > bounds[1],
          )
        )
          throw new EngineError('invalid_state');
      }
    },
    reduce(state, action, config) {
      const { round, end } = action.values;
      if (action.ownerId !== config.ownerIds[0] || round !== state.eventCount + 1)
        throw new EngineError('invalid_command');
      if (isTableSheet(id)) return tableResult(id, state, action.values, config.ownerIds);
      const points = config.ownerIds.map((_, i) => action.values[`p${i}`]!);
      if (
        (end !== 0 && (end !== 1 || spec.target !== undefined)) ||
        Object.keys(action.values).length !== points.length + 2 ||
        points.some(
          (n) =>
            !Number.isFinite(n) ||
            Math.abs(n) > 10000 ||
            (id === 'tarot' ? !Number.isInteger(n * 2) : !Number.isInteger(n)),
        ) ||
        (id === 'tarot' && points.reduce((a, b) => a + b, 0) !== 0) ||
        (id === 'uno' && (points.some((n) => n < 0) || points.filter((n) => n > 0).length > 1))
      )
        throw new EngineError('invalid_command');
      const totals = Object.fromEntries(
        config.ownerIds.map((id, i) => [id, state.totals[id]! + points[i]!]),
      );
      const best = (spec.lowest ? Math.min : Math.max)(...Object.values(totals));
      const finished =
        !!spec.final ||
        end === 1 ||
        (spec.target !== undefined && Math.max(...Object.values(totals)) >= spec.target);
      return {
        totals,
        eventCount: round,
        status: finished ? 'finished' : 'in_progress',
        winnerIds: finished ? config.ownerIds.filter((id) => totals[id] === best) : [],
      };
    },
  });
  return Object.freeze({
    ...engine,
    definition,
    supportedModes: definition.supportedModes,
    validateConfig(input: unknown) {
      const config = engine.validateConfig(input);
      checkSheet(config);
      return config;
    },
  });
}
