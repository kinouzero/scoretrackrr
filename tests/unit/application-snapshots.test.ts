import { openDatabase } from '../fixtures/database';
import { describe, expect, it } from 'vitest';
import { entryDraftScope } from '#lib/application/entry-draft';
import { versionForSetting } from '#lib/application/game-settings';
import { journalEntryLabel } from '#lib/application/journal-labels';
import { matchOptions } from '#lib/application/match-options';
import { petanqueEndLabel } from '#lib/application/petanque-labels';
import { ruleGuide } from '#lib/application/rule-guide';
import { previewScore } from '#lib/application/score-preview';
import { skullCounterLimits } from '#lib/application/skull-counters';
import type { GameVersionRecord, JsonObject, MatchRecord } from '#lib/domain/records';
import { createGame, matchEngineConfig } from '#lib/domain/games/engine';
import { x01Version } from '#lib/domain/games/darts';
import { cricketVersion } from '#lib/domain/games/cricket';
import { configuredYamsVersion, defaultYamsOptions } from '#lib/domain/games/yams';
import { configuredSixNimmtVersion } from '#lib/domain/games/six-nimmt';
import { configuredSkullKingVersion } from '#lib/domain/games/skull-king';
import { scoreSheetVersion } from '#lib/domain/games/score-sheets';
import { four21Version } from '#lib/domain/games/four21';
import { flip7Version } from '#lib/domain/games/flip7';
import { farkleVersion } from '#lib/domain/games/farkle';
import {
  assertPetanqueMatch,
  petanqueCommand,
  petanqueSides,
  petanqueVersion,
  validatePetanqueCommand,
} from '#lib/domain/games/petanque';
import { MatchJournal, seedJournal, startGame, timestamp } from '../fixtures/journal';

function snapshot(version: GameVersionRecord, settings: JsonObject = {}, count = 2): MatchRecord {
  const ids = ['alice', 'lucas', 'emma'].slice(0, count);
  return {
    id: 'snapshot',
    gameVersionId: version.id,
    rulesSnapshot: version,
    organizerPlayerId: 'alice',
    mode: 'individual',
    status: 'in_progress',
    version: 1,
    settingsSnapshot: { engineConfig: { mode: 'individual', ownerIds: ids }, ...settings },
    playersSnapshot: ids.map((id) => ({ id, displayName: id, color: '#222222' })),
    teamsSnapshot: [],
    createdAt: timestamp,
    updatedAt: timestamp,
  };
}
function teamMatch(version: GameVersionRecord, settings: JsonObject): MatchRecord {
  const saved = snapshot(version, settings, 3);
  return {
    ...saved,
    mode: 'teams',
    settingsSnapshot: settings,
    teamsSnapshot: saved.playersSnapshot.map(({ id, color }, i) => ({
      id: 'side' + i,
      name: 'Team ' + i,
      color,
      playerIds: [id],
    })),
  };
}
const custom = (definition: JsonObject) =>
  snapshot({
    id: 'custom-v1',
    gameId: 'custom',
    rulesetVersion: '1',
    schemaVersion: 1,
    publishedAt: timestamp,
    definition,
  });
const keys = (rows: { key: string }[]) => rows.map((row) => row.key);
const tags = (saved: MatchRecord) =>
  Object.fromEntries(matchOptions(saved).map((item) => [item.key, item.values]));
function initial(saved: MatchRecord) {
  const game = createGame(saved.rulesSnapshot);
  return game.initialState(game.validateConfig(matchEngineConfig(saved)));
}

describe('options and rules from the played version', () => {
  it.each([
    ['skyjo', 'lowest', 'threshold', 100],
    ['uno', 'highest', 'threshold', 500],
    ['scrabble', 'highest', 'manualEnd', undefined],
    ['qwixx', 'highest', 'finalEnd', undefined],
  ] as const)('uses the goal and ending of %s', (id, goal, ending, target) => {
    const guide = ruleGuide(snapshot(scoreSheetVersion(id, timestamp)));
    expect(guide.goal.key).toBe('scoreSheet.' + goal);
    expect(guide.ending[0]?.key).toBe('scoreSheet.' + ending);
    expect(guide.ending[0]?.values?.target).toBe(target);
    expect(guide.scoring[0]?.value.key).toBe('scoreSheet.' + id + '.scoring');
    expect(guide.sources.length).toBeGreaterThan(0);
  });
  it('distinguishes best of legs, best of sets, and a race to a fixed set count', () => {
    const version = x01Version(301, true, timestamp);
    const legs = { legsFormat: 'bestOf', legsToWin: 3, startingRule: 'alternate' };
    const single = snapshot(version, { dartsMatch: legs, dartsCorkWinnerId: 'removed' });
    expect(tags(single)).toMatchObject({ bestOfLegs: { count: 5 } });
    expect(tags(single)).not.toHaveProperty('dartsCork');
    expect(ruleGuide(single).ending).toContainEqual({
      key: 'ruleGuide.dartsSeries.bestOfLegs',
      values: { count: 5 },
    });
    const series = teamMatch(version, {
      dartsCorkWinnerId: 'side1',
      dartsMatch: { ...legs, setsFormat: 'bestOf', setsToWin: 2 },
    });
    expect(tags(series)).toMatchObject({
      dartsCork: { name: 'Team 1' },
      bestOfLegsPerSet: { count: 5 },
      bestOfSets: { count: 3 },
      freePlay: {},
    });
    const guide = ruleGuide(series);
    expect(guide.ending).toEqual(
      expect.arrayContaining([
        { key: 'ruleGuide.dartsSeries.bestOfLegsPerSet', values: { count: 5 } },
        { key: 'ruleGuide.dartsSeries.bestOfSets', values: { count: 3 } },
        { key: 'ruleGuide.dartsSeries.sets', values: { legs: 3, sets: 2 } },
      ]),
    );
    expect(keys(guide.notes)).toContain('ruleGuide.dartsSeries.freePlay');
    const race = snapshot(version, { dartsMatch: { legsToWin: 2, setsToWin: 3 } });
    expect(tags(race)).toMatchObject({ legsPerSet: { count: 2 }, sets: { count: 3 } });
    expect(keys(ruleGuide(race).ending)).not.toContain('ruleGuide.dartsSeries.bestOfSets');
  });
  it('does not substitute an X01 preset when a Cricket option is unavailable', () => {
    const cricket = cricketVersion(true, timestamp);
    const versions = [x01Version(301, false, timestamp), cricket];
    expect(versionForSetting(cricket, versions, 'cricketPoints', false)).toBeUndefined();
  });
  it('keeps the fixed four-kind and disabled Yams bonuses visible', () => {
    const version = configuredYamsVersion(
      { ...defaultYamsOptions, fourKind: 'fixed40', extraYamsBonus: false, joker: false },
      timestamp,
    );
    expect(tags(snapshot(version))).toMatchObject({
      yamsFourKind: { mode: 'fixed40' },
      yamsExtraBonus: { enabled: 'no' },
      yamsJoker: { enabled: 'no' },
    });
  });
  it('describes the active advanced Rascal options without duel or classic bonuses', () => {
    const version = configuredSkullKingVersion(
      { scoring: 'rascal', advancedCards: true, expansion: true, loot: true },
      timestamp,
    );
    const saved = snapshot(version, {}, 3);
    expect(tags(saved)).toMatchObject({
      skullAdvanced: {},
      skullExpansion: {},
      skullLoot: { enabled: 'yes' },
    });
    const guide = ruleGuide(saved);
    expect(keys(guide.play)).not.toContain('ruleGuide.skull.duel');
    expect(keys(guide.notes)).toEqual(
      expect.arrayContaining(
        ['rascal', 'advanced', 'expansion', 'loot'].map((key) => 'ruleGuide.skull.' + key),
      ),
    );
    expect(keys(guide.notes)).not.toContain('ruleGuide.skull.bonuses');
    expect(guide.scoring).toHaveLength(4);
  });
  it('distinguishes the 11-card joker deal from the two-round Surprises expansion', () => {
    const jokers = snapshot(
      configuredSixNimmtVersion(
        { expansion: 'jokers', passCards: true, variableRows: true },
        timestamp,
      ),
    );
    expect(tags(jokers)).toMatchObject({
      passCards: {},
      variableRows: {},
      bullheads: { count: 66 },
    });
    const notes = ruleGuide(jokers).notes;
    expect(keys(notes)).toEqual(
      expect.arrayContaining([
        'ruleGuide.six.jokers',
        'ruleGuide.six.passCards',
        'ruleGuide.six.variableRows',
      ]),
    );
    expect(notes).toContainEqual({ key: 'ruleGuide.six.record', values: { cards: 11 } });
    const surprises = snapshot(
      configuredSixNimmtVersion(
        { expansion: 'surprises', passCards: false, variableRows: false },
        timestamp,
      ),
    );
    expect(tags(surprises)).toMatchObject({ rounds: { count: 2 } });
    const guide = ruleGuide(surprises);
    expect(keys(guide.play)).toContain('ruleGuide.six.surprisesDeal');
    expect(keys(guide.notes)).toContain('ruleGuide.six.surprisesRecord');
    expect(keys(guide.ending)).toContain('ruleGuide.six.surprisesFinish');
  });
  it('handles incomplete legacy field descriptors and a round limit with no target', () => {
    const guide = ruleGuide(
      custom({ fields: [null, { id: 'goal' }], turns: { rounds: 3 }, ties: 'continue' }),
    );
    expect(guide.scoring).toHaveLength(1);
    expect(guide.notes).toEqual([
      { key: 'ruleGuide.custom.highest' },
      { key: 'ruleGuide.custom.rounds', values: { count: 3 } },
    ]);
    expect(keys(guide.ending)).toEqual(['ruleGuide.custom.continue']);
    expect(ruleGuide(custom({})).scoring).toEqual([]);
  });
});

describe('pétanque ends', () => {
  const config = { target: 13, boulesPerPlayer: 3, firstThrowOwnerId: 'alice' };
  const match = snapshot(petanqueVersion(13, timestamp, 'individual'), config);
  const sides = petanqueSides(match);
  it('marks free play for three teams', () => {
    const multi = teamMatch(petanqueVersion(13, timestamp, 'teams'), {
      ...config,
      firstThrowOwnerId: 'side0',
    });
    assertPetanqueMatch(multi);
    expect(keys(ruleGuide(multi).notes)).toContain('ruleGuide.petanque.freePlay');
    expect(tags(multi)).toHaveProperty('freePlay');
  });
  it('describes void ends and awards unplayed boules after a dead jack without committing a score', () => {
    const state = initial(match);
    const dead = petanqueCommand({ type: 'dead_jack', remaining: [0, 2] }, sides, 3);
    expect(petanqueEndLabel(match, dead)).toContain('lucas');
    expect(petanqueEndLabel(match, dead)).toContain('0 / 2');
    expect(previewScore(match, state, dead).changes).toEqual([
      { id: 'lucas', before: 0, after: 2, delta: 2 },
    ]);
    expect(state.totals.lucas).toBe(0);
    const empty = petanqueCommand({ type: 'void' }, sides, 3);
    expect(petanqueEndLabel(match, empty)).toContain('no points');
    expect(petanqueEndLabel(match, { ...dead, ownerId: 'former' })).toContain('former');
  });
  it('rejects invalid snapshots, duplicate teams, and unrecognized end kinds', () => {
    expect(() => assertPetanqueMatch({ ...match, gameVersionId: 'changed' })).toThrow(
      'invalid_rules',
    );
    expect(() => petanqueCommand({ type: 'void' }, [sides[0]!, sides[0]!], 3)).toThrow(
      'invalid_config',
    );
    expect(() => petanqueCommand({ type: 'unknown' } as never, sides, 3)).toThrow(
      'invalid_command',
    );
    expect(() =>
      validatePetanqueCommand(match, {
        type: 'record',
        ownerId: 'alice',
        values: { kind: 3, points: 2 },
      }),
    ).toThrow('invalid_command');
    expect(() =>
      petanqueCommand({ type: 'points', teamId: 'former', points: 2 }, sides, 3),
    ).toThrow('invalid_command');
  });
});

it('shows running points in a Farkle preview before banking', () => {
  const saved = snapshot(farkleVersion(5000, 0, timestamp));
  const preview = previewScore(saved, initial(saved), {
    type: 'record',
    ownerId: 'alice',
    values: {
      kind: 0,
      d1: 1,
      d2: 2,
      d3: 3,
      d4: 4,
      d5: 6,
      d6: 6,
      keep: 1,
    },
  });
  expect(preview).toMatchObject({
    pending: 100,
    finished: false,
    changes: [{ id: 'alice', before: 0, after: 0, delta: 0 }],
  });
});

it('uses the draft fallback before a start and after cancellation', async () => {
  const db = openDatabase();
  await seedJournal(db);
  const empty = await new MatchJournal(db).read('match');
  expect(entryDraftScope(empty)).toBe('0:' + empty.projection.status);
  const { submit } = await startGame(db, 'match');
  const canceled = await submit({ type: 'cancel' });
  expect(entryDraftScope(canceled)).toBe('2:cancelled');
});

it('formats legacy, tiebreak and checkout events even without a score delta', () => {
  const event = {
    id: 'record',
    matchId: 'snapshot',
    commandId: 'command',
    sequence: 1,
    actorPlayerId: 'alice',
    payload: {},
    timestamp,
  };
  function label(saved: MatchRecord, values: Record<string, number>) {
    return journalEntryLabel(saved, {
      action: { type: 'record', ownerId: 'alice', values },
      event,
    });
  }
  expect(label(snapshot(flip7Version(timestamp)), { nextRound: 1, round: 3 })).toBe(
    'Starting round 4',
  );
  expect(label(snapshot(four21Version(timestamp)), { best: 0, worst: 1 })).toContain(
    'alice wins, lucas',
  );
  expect(label(snapshot(x01Version(301, true, timestamp)), { total: 40, checkout: 1 })).toContain(
    'double-out confirmed',
  );
  expect(
    label(snapshot(configuredYamsVersion(defaultYamsOptions, timestamp)), {
      category: 1,
      points: 6,
    }),
  ).toContain('6');
  expect(label(custom({}), { points: 3, penalty: -2 })).toContain('3 · -2');
});

it('does not increase Skull King capture limits with invalid or inherited counters', () => {
  const a = { won: null, bid: 1, c14: 0, b14: 0, mermaids: 0, pirates: 0, king: 0 };
  const entries = { a, b: { ...a, won: 1, king: -1 } };
  expect(skullCounterLimits(entries, {}, 'a', 2, { loot: 4, king: 1 })).toMatchObject({
    loot: 2,
    king: 1,
  });
  const caps = Object.create({ loot: 4 });
  expect(skullCounterLimits(entries, {}, 'a', 2, caps).loot).toBe(0);
});
