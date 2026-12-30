import { EngineError } from '#lib/domain/engine/types';
import type { GameVersionRecord, JsonObject, JsonValue } from '#lib/domain/records';
import { isScoreSheet, scoreSheetSpec, scoreSheetVersion } from '#lib/domain/games/score-sheets';
import { gameLineup, type GameLineup } from '#lib/domain/games/lineup';
import { createGame } from '#lib/domain/games/engine';
import { x01Version } from '#lib/domain/games/darts';
import { cricketVersion } from '#lib/domain/games/cricket';
import { dartsCorkOrder } from '#lib/domain/games/darts-cork';
import {
  bestOfLength,
  dartsMatchOptions,
  MAX_DARTS_LEGS_PER_SET,
  MAX_DARTS_LEGS_TO_WIN,
  MAX_DARTS_SETS_TO_WIN,
} from '#lib/domain/games/darts-match';
import { farkleVersion } from '#lib/domain/games/farkle';
import { flip7Version } from '#lib/domain/games/flip7';
import { four21Version } from '#lib/domain/games/four21';
import { molkkyVersion } from '#lib/domain/games/molkky';
import { petanqueVersion } from '#lib/domain/games/petanque';
import { configuredSixNimmtVersion, SURPRISES_MAX_PLAYERS } from '#lib/domain/games/six-nimmt';
import { configuredSkullKingVersion } from '#lib/domain/games/skull-king';
import { configuredTimesUpVersion, defaultTimesUpOptions } from '#lib/domain/games/times-up';
import { configuredYamsVersion, defaultYamsOptions } from '#lib/domain/games/yams';
import {
  labels,
  numbers,
  numeric,
  range,
  readFields,
  select,
  toggle,
  type Message,
} from './fields';
import type { Field, Lang, Values } from './types';

interface Options extends GameLineup {
  options: Field[];
  maxLegsPerSet?: number;
  surprisesMax?: number;
  rules: string;
}

// Only cumulative score sheets where players can still play without a running total.
const suspenseGames = new Set([
  '6-qui-prend',
  'skyjo',
  'rummy',
  'uno',
  'dominoes',
  'scrabble',
  'tarot',
  'belote',
  'skull-king',
  'flip-7',
]);

// Options and translated rules only depend on the built-in game and language.
const catalogOptions = new Map<string, Options>();
export function gameOptions(gameId: string, lang: Lang): Options {
  const key = lang + '/' + gameId;
  let spec = catalogOptions.get(key);
  if (!spec) {
    spec = buildOptions(gameId, lang);
    if (suspenseGames.has(gameId))
      spec.options.push(toggle('suspense', labels(lang)('native.suspense')));
    catalogOptions.set(key, spec);
  }
  return spec;
}

function buildOptions(gameId: string, lang: Lang): Options {
  const t = labels(lang);
  const rules = (...keys: Message[]) => keys.map((key) => t(key)).join(' ');
  const defaults: Options = { ...gameLineup(gameId), options: [], rules: '' };
  if (isScoreSheet(gameId)) {
    const spec = scoreSheetSpec(gameId);
    return {
      ...defaults,
      rules: rules(
        `scoreSheet.${gameId}.hint`,
        `scoreSheet.${gameId}.scoring`,
        gameId === 'trio'
          ? 'scoreSheet.trio.goal'
          : spec.lowest
            ? 'scoreSheet.lowest'
            : 'scoreSheet.highest',
      ),
    };
  }
  switch (gameId) {
    case 'petanque':
      return {
        ...defaults,
        options: [
          numbers('target', t('petanque.target'), [13, 11]),
          numbers('boulesPerPlayer', t('petanque.boules'), [3, 2]),
        ],
        rules: rules(
          'ruleGuide.petanque.start',
          'ruleGuide.petanque.turn',
          'ruleGuide.petanque.measure',
          'ruleGuide.petanque.next',
        ),
      };
    case 'darts':
    case 'cricket': {
      const cricket = gameId === 'cricket';
      const formats = (limit: number) =>
        range(limit - 1, 2).flatMap(
          (n) =>
            [
              [n, t('dartsMatch.firstTo') + ' ' + n],
              ['bestOf' + n, t('dartsMatch.bestOf') + ' ' + bestOfLength(n)],
            ] as const,
        );
      const opts = cricket
        ? [toggle('cricketPoints', t('parameters.labels.cricketPoints'), true)]
        : [
            numbers('start', t('parameters.x01Start'), [101, 201, 301, 401, 501, 601, 701], 301),
            toggle('doubleOut', t('parameters.labels.doubleOut')),
            select('entry', t('darts.entryMode'), [
              ['dart', t('darts.perDart')],
              ['visit', t('darts.perVisit')],
            ]),
          ];
      return {
        ...defaults,
        maxLegsPerSet: MAX_DARTS_LEGS_PER_SET,
        options: [
          ...opts,
          select('legs', t('dartsMatch.legsFormat'), [
            [1, t('native.oneLeg')],
            ...formats(MAX_DARTS_LEGS_TO_WIN),
          ]),
          select('sets', t('dartsMatch.setsFormat'), [
            [1, t('native.noSets')],
            ...formats(MAX_DARTS_SETS_TO_WIN),
          ]),
          select('startingRule', t('dartsMatch.startRule'), [
            ['alternate', t('dartsMatch.alternate')],
            ['loser', t('dartsMatch.loser')],
          ]),
          numeric('cork', t('native.corkPosition'), 0, 16),
        ],
        rules: cricket
          ? rules(
              'ruleGuide.cricket.goal',
              'ruleGuide.cricket.targets',
              'ruleGuide.cricket.turn',
              'ruleGuide.cricket.close',
              'dartsMatch.setupHint',
            )
          : rules(
              'ruleGuide.x01.turn',
              'ruleGuide.x01.subtract',
              'ruleGuide.x01.finish',
              'dartsMatch.setupHint',
            ),
      };
    }
    case '421':
      return {
        ...defaults,
        rules: rules(
          'ruleGuide.four21.goal',
          'ruleGuide.four21.charge',
          'ruleGuide.four21.discharge',
          'ruleGuide.four21.finish',
        ),
      };
    case '5000-10000':
      return {
        ...defaults,
        options: [
          toggle('target10000', t('parameters.labels.target10000')),
          toggle('entry500', t('parameters.labels.entry500')),
        ],
        rules: rules('ruleGuide.farkle.roll', 'ruleGuide.farkle.keep', 'ruleGuide.farkle.risk'),
      };
    case 'molkky':
      return {
        ...defaults,
        rules: rules(
          'ruleGuide.molkky.goal',
          'ruleGuide.molkky.throw',
          'ruleGuide.molkky.over',
          'ruleGuide.molkky.elimination',
        ),
      };
    case '6-qui-prend':
      return {
        ...defaults,
        surprisesMax: SURPRISES_MAX_PLAYERS,
        options: [
          select('expansion', t('native.expansion'), [
            ['none', t('native.noExpansion')],
            ['jokers', t('sixNimmt.jokers')],
            ['surprises', t('sixNimmt.surprises')],
          ]),
          toggle('passCards', t('sixNimmt.passCards')),
          toggle('variableRows', t('sixNimmt.variableRows')),
        ],
        rules: rules(
          'ruleGuide.six.goal',
          'ruleGuide.six.choose',
          'ruleGuide.six.place',
          'ruleGuide.six.sixth',
          'ruleGuide.six.finish',
        ),
      };
    case 'skull-king':
      return {
        ...defaults,
        options: [
          toggle('advancedCards', t('skull.advancedCards')),
          toggle('expansion', t('skull.expansion')),
          toggle('loot', t('skull.loot')),
          toggle('rascal', t('skull.rascal')),
        ],
        rules: rules(
          'ruleGuide.skull.goal',
          'ruleGuide.skull.duel',
          'ruleGuide.skull.bid',
          'ruleGuide.skull.tricks',
          'ruleGuide.skull.record',
          'ruleGuide.skull.finish',
        ),
      };
    case 'times-up':
      return {
        ...defaults,
        options: [
          numeric('cardCount', t('timesUp.cardCount'), 1, 1000, defaultTimesUpOptions.cardCount),
          numeric(
            'durationSeconds',
            t('timesUp.durationSeconds'),
            1,
            600,
            defaultTimesUpOptions.durationSeconds,
          ),
        ],
        rules: rules(
          'ruleGuide.timesUp.goal',
          'ruleGuide.timesUp.rotate',
          'ruleGuide.timesUp.finish',
        ),
      };
    case 'flip-7':
      return {
        ...defaults,
        rules: rules(
          'ruleGuide.flip.goal',
          'ruleGuide.flip.choice',
          'ruleGuide.flip.duplicate',
          'ruleGuide.flip.seven',
          'ruleGuide.flip.finish',
        ),
      };
    case 'yams':
      return {
        ...defaults,
        options: [
          toggle('upperBonus', t('parameters.labels.upperBonus'), defaultYamsOptions.upperBonus),
          toggle('fixedFourKind', t('yams.fixedFourKind')),
          numeric(
            'smallStraight',
            t('yams.smallStraightValue'),
            1,
            1000,
            defaultYamsOptions.smallStraight,
          ),
          numeric(
            'largeStraight',
            t('yams.largeStraightValue'),
            1,
            1000,
            defaultYamsOptions.largeStraight,
          ),
          toggle('extraYamsBonus', t('yams.extraYamsBonus'), defaultYamsOptions.extraYamsBonus),
          toggle('joker', t('yams.joker'), defaultYamsOptions.joker),
        ],
        rules: rules(
          'ruleGuide.yams.goal',
          'ruleGuide.yams.roll',
          'ruleGuide.yams.choose',
          'ruleGuide.yams.turns',
          'ruleGuide.yams.finish',
        ),
      };
    default:
      throw new EngineError('invalid_rules');
  }
}

export function setup(
  gameId: string,
  teams: boolean,
  owners: string[],
  values: Values,
  at: string,
): { version: GameVersionRecord; settings: JsonObject } {
  const spec = gameOptions(gameId, 'en');
  if (
    owners.length < spec.min ||
    owners.length > spec.max ||
    (teams ? spec.teams === 'none' : spec.teams === 'only')
  )
    throw new EngineError('invalid_config');
  const v = readFields(spec.options, values);
  if (gameId === 'skull-king' && owners.length === 2) v.loot = 'false';
  const mode = teams ? 'teams' : 'individual';
  const cork = Number(v.cork);
  const ownerIds = cork > 0 ? dartsCorkOrder(owners, owners[cork - 1]) : [...owners];
  const { version, settings } = configuredRules(gameId, teams, v, at, ownerIds[0]!);
  if (cork > 0) settings.dartsCorkWinnerId = ownerIds[0]!;
  createGame(version, settings.dartsMatch).validateConfig({ mode, ownerIds });
  return { version, settings: { ...settings, engineConfig: { mode, ownerIds } } };
}

// The same rule factories validate a saved configuration before it replaces a
// previous favorite. The starting participant is only known at match creation.
export function configuredRules(
  gameId: string,
  teams: boolean,
  v: Values,
  at: string,
  firstStarterId = '',
) {
  const on = (key: string) => v[key] === 'true';
  const mode = teams ? 'teams' : 'individual';
  const settings: Record<string, JsonValue> = {};
  if (suspenseGames.has(gameId) && on('suspense')) settings.suspense = true;
  let version: GameVersionRecord;
  if (isScoreSheet(gameId)) version = scoreSheetVersion(gameId, at);
  else
    switch (gameId) {
      case 'petanque': {
        const target = v.target === '11' ? 11 : 13;
        version = petanqueVersion(target, at, mode);
        Object.assign(settings, {
          target,
          boulesPerPlayer: Number(v.boulesPerPlayer),
          firstThrowOwnerId: firstStarterId,
        });
        break;
      }
      case 'darts':
      case 'cricket': {
        version =
          gameId === 'cricket'
            ? cricketVersion(on('cricketPoints'), at)
            : x01Version(Number(v.start), on('doubleOut'), at);
        if (v.entry === 'visit') settings.dartsEntry = 'visit';
        if (v.legs !== '1' || v.sets !== '1') {
          const legsToWin = Number(v.legs!.replace('bestOf', ''));
          const setsToWin = Number(v.sets!.replace('bestOf', ''));
          settings.dartsMatch = {
            ...dartsMatchOptions({
              firstStarterId,
              startingRule: v.startingRule,
              legsToWin,
              ...(v.legs!.startsWith('bestOf') ? { legsFormat: 'bestOf' } : {}),
              ...(setsToWin > 1 ? { setsToWin } : {}),
              ...(v.sets!.startsWith('bestOf') ? { setsFormat: 'bestOf' } : {}),
            }),
          };
        }
        break;
      }
      case '421':
        version = four21Version(at);
        break;
      case '5000-10000':
        version = farkleVersion(on('target10000') ? 10000 : 5000, on('entry500') ? 500 : 0, at);
        break;
      case 'molkky':
        version = molkkyVersion(at);
        break;
      case '6-qui-prend':
        version = configuredSixNimmtVersion(
          {
            expansion:
              v.expansion === 'surprises'
                ? 'surprises'
                : v.expansion === 'jokers'
                  ? 'jokers'
                  : 'none',
            passCards: on('passCards'),
            variableRows: on('variableRows'),
          },
          at,
        );
        break;
      case 'skull-king':
        version = configuredSkullKingVersion(
          {
            advancedCards: on('advancedCards'),
            expansion: on('expansion'),
            loot: on('loot'),
            scoring: on('rascal') ? 'rascal' : 'classic',
          },
          at,
        );
        break;
      case 'times-up':
        version = configuredTimesUpVersion(
          { cardCount: Number(v.cardCount), durationSeconds: Number(v.durationSeconds) },
          at,
        );
        break;
      case 'flip-7':
        version = flip7Version(at);
        break;
      case 'yams':
        version = configuredYamsVersion(
          {
            upperBonus: on('upperBonus'),
            fourKind: on('fixedFourKind') ? 'fixed40' : 'sum',
            smallStraight: Number(v.smallStraight),
            largeStraight: Number(v.largeStraight),
            extraYamsBonus: on('extraYamsBonus'),
            joker: on('joker'),
          },
          at,
        );
        break;
      default:
        throw new EngineError('invalid_rules');
    }
  return { version, settings };
}
