import { expect, it, vi } from 'vitest';
import { addPlayers, openSession } from '../fixtures/native';
import { EngineError } from '#lib/domain/engine/types';
import { StorageError } from '#lib/storage/errors';
import { BackupLimitError } from '#lib/storage/backup';
import * as storage from '../../src/native/library';
import { priorSetups } from '../../src/native/migration';
import { commands, controls } from '../../src/native/games';
import { gameOptions, configuredRules, setup } from '../../src/native/options';
import { select, labels } from '../../src/native/fields';
import { restoreVisits } from '../../src/native/ble';
import { dartsPanel } from '../../src/native/board';
import { copyBoundedJson, parseConfig } from '#lib/domain/engine/validation';
import type { JsonObject } from '#lib/domain/records';
import { matchEngineConfig } from '#lib/domain/games/engine';
import {
  createMatchList,
  detail,
  gameName,
  journal,
  revisions,
  summary,
} from '../../src/native/matches';
import { counterDefinition } from '#lib/domain/games/counter';
import { observed, suggestions } from '../../src/native/playing-time';
import { insights } from '../../src/native/insights';

it('restores legacy inline presets and ignores broken tournament formats without losing valid entries', () => {
  const call = openSession();
  addPlayers(call, 2);
  const backup = JSON.parse(call('snapshot').export);
  delete backup.tables.players[0].avatar;
  const presets = [
    { matchMode: true, legsToWin: 2, setsToWin: 3, setsFormat: 'bestOf' },
    { matchMode: 'yes' },
    { matchMode: true, legsToWin: 2, setsFormat: 'bestOf' },
    { matchMode: true, legsToWin: 2, setsFormat: 'unknown', setsToWin: 3 },
  ].map((options, i) => ({ id: String(i), gameId: 'darts', name: 'Preset ' + i, options }));
  const loaded = call('init', {
    state: JSON.stringify({ version: 1, backup: JSON.stringify(backup), presets }),
  });
  expect(loaded.migration.setups.darts).toMatchObject({ legs: '2', sets: 'bestOf3' });
  expect(loaded.view.players[0].avatar).toBe('initials');
});

it.each(['{', 'null', JSON.stringify(Array(41).fill({}))])(
  'isolates malformed optional settings %#',
  (raw) => {
    expect(priorSetups(raw, { players: [], teams: [], gameVersions: [] })).toEqual({
      setups: {},
      orders: {},
    });
  },
);

it('ignores malformed and unrelated board markers after recovery', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const {
    state,
    view: { match },
  } = call('create', { gameId: 'darts', members });
  for (const pendingChange of [
    { id: 1, owner: members[0] },
    { id: match.id, owner: 'missing' },
    { id: match.id, owner: null },
  ]) {
    const reopened = call('init', {
      state: JSON.stringify({ ...JSON.parse(state), pendingChange }),
      matchId: match.id,
    });
    expect(reopened.view.match.revision).toBe(match.revision);
    expect(JSON.parse(reopened.state).pendingChange).toBeUndefined();
  }
});

it('checks legacy cloud copies where the only team and its players were deleted', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const team = call('team', { name: 'Old', members }).savedId;
  call('deleteTeam', { id: team });
  call('deletePlayers', { members });
  const backup = call('snapshot').export;
  const cloud = (cleared: boolean) => JSON.stringify({ version: 2, backup, cleared, presets: [] });
  call('inspect', { data: cloud(false) }, false);
  expect(call('inspect', { data: cloud(true) }).overview).toMatchObject({ players: 0, teams: 0 });
});

it('requires confirmation if saving local changes encounters a storage conflict', () => {
  const call = openSession();
  const before = call('snapshot').export;
  const failure = vi.spyOn(storage, 'localFile').mockImplementationOnce(() => {
    throw new StorageError('conflict');
  });
  try {
    expect(call('player', { name: 'Pending' }, false).error).toMatch(/conflict/i);
    expect(call('snapshot').export).toEqual(before);
  } finally {
    failure.mockRestore();
  }
});

it('checks the size of the local envelope after including device preferences', () => {
  const lib = storage.openLibrary();
  lib.preferences.notes = 'x'.repeat(24 * 1024 * 1024);
  expect(() => storage.localFile(lib)).toThrow(BackupLimitError);
  expect(JSON.parse(storage.portable(lib))).not.toHaveProperty('preferences');
});

it('prevents commands on a paused scorecard, rejects unknown operations, and recovers the latest match', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const { id } = call('create', { gameId: 'molkky', members }).view.match;
  call('unknown', { id }, false);
  const lib = storage.openLibrary(call('pause', { id }).state);
  const match = storage.tables(lib).matches[0]!;
  const view = journal(lib, match);
  expect(() => commands(match, view, 'score', { points: '3' })).toThrow(EngineError);
  expect(revisions(match, { ...view, audit: [] }).revision).toBe(id);
  expect(() =>
    controls(
      { ...match, rulesSnapshot: { ...match.rulesSnapshot, gameId: 'unknown' } },
      view,
      'en',
    ),
  ).toThrow(EngineError);
  const copy = call('create', { repeatId: id }).view.match;
  expect(copy.id).not.toBe(id);
  expect(call('inspect').overview.latest.name).toBe(copy.name);
  call('create', { repeatId: copy.id }, false);
});

it.each(['en', 'fr'] as const)(
  'shows a stable unknown game name in %s without allowing invalid setup',
  (lang) => {
    expect(gameName('future-game', lang)).toBe('future-game');
    expect(() => gameOptions('future-game', lang)).toThrow(EngineError);
    expect(() => configuredRules('future-game', false, {}, '')).toThrow(EngineError);
    expect(() => select('entry', 'Scores', [])).toThrow(EngineError);
  },
);

it('creates custom sets and an opening threshold for dice games', () => {
  const owners = ['left', 'right'];
  const darts = setup('darts', false, owners, { legs: 'bestOf2', sets: 'bestOf2' }, '');
  expect(darts.settings.dartsMatch).toMatchObject({ setsFormat: 'bestOf', setsToWin: 2 });
  expect(
    setup('5000-10000', false, owners, { entry500: 'true' }, '').version.definition,
  ).toMatchObject({ entry: 500 });
});

it('keeps favorites and saved groups independent and rejects stale actions', () => {
  const call = openSession();
  const members = addPlayers(call, 3);
  const id = call('friendGroup', { name: 'First', members }).savedId;
  const second = call('friendGroup', { name: 'Second', members: members.slice(0, 2) }).savedId;
  const renamed = call('friendGroup', { id, name: 'Renamed', members });
  expect(renamed.view.friendGroups.map((g: { name: string }) => g.name).sort()).toEqual([
    'Renamed',
    'Second',
  ]);
  call('deleteGroup', { id });
  call('deleteGroup', { id: second });
  call('deleteGroup', { id: second }, false);
  const game = { id: 'darts' };
  call('favorite', game);
  call('favorite', game);
  expect(call('inspect').overview.favorites).toBe(0);
});

it.each(['changeNight', 'finishNight', 'deleteCompetition', 'create'])(
  'rejects %s without an available competition',
  (op) => {
    const call = openSession();
    const snapshot = call('snapshot').export;
    call(
      op,
      { id: 'missing', competitionId: 'missing', gameId: 'darts', members: [], expected: 0 },
      false,
    );
    expect(call('snapshot').export).toEqual(snapshot);
  },
);

it('keeps handoff local and safely handles unknown tables and invalid checkout offsets', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const lib = storage.openLibrary(
    call('create', { gameId: 'darts', members, values: { start: '101' } }).state,
  );
  const match = storage.tables(lib).matches[0]!;
  const view = journal(lib, match);
  lib.handoffs.set('gone', { id: 'gone', owner: members[0]! });
  restoreVisits(lib);
  expect(lib.handoffs.size).toBe(0);
  const ctx = {
    match,
    view,
    config: parseConfig(matchEngineConfig(match)),
    lang: 'en' as const,
    t: labels('en'),
    name: (id: string) => id,
  };
  const pending = dartsPanel(ctx, 0, members[0]);
  expect(pending.actions[0]!.run({})).toEqual([]);
  expect(dartsPanel(ctx, Number.MAX_SAFE_INTEGER).checkouts).toEqual(dartsPanel(ctx).checkouts);
});

it('hides an orphaned team from the legacy cloud preview when all its members are deleted', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  call('team', { name: 'Archive', members });
  const cloud = JSON.parse(call('snapshot').export);
  for (const player of cloud.tables.players) player.deletedAt = cloud.exportedAt;
  expect(
    call('inspect', {
      data: JSON.stringify({ version: 2, backup: JSON.stringify(cloud), presets: [] }),
    }).overview,
  ).toMatchObject({ players: 0, teams: 0 });
});

it('renders a legacy counter as read-only when the catalog has no scoring form', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const lib = storage.openLibrary(call('create', { gameId: 'molkky', members }).state);
  const source = storage.tables(lib).matches[0]!;
  const gameId = 'custom-counter';
  const definition = counterDefinition(gameId, '1', {
    initialScore: 0,
    minimum: 0,
    maximum: 10,
    direction: 'highest',
  });
  const rulesSnapshot = {
    ...source.rulesSnapshot,
    id: 'counter-v1',
    gameId,
    rulesetVersion: '1',
    definition: copyBoundedJson(definition) as JsonObject,
  };
  const match = { ...source, rulesSnapshot, gameVersionId: rulesSnapshot.id };
  const restored = detail(lib, match, 'en');
  expect(restored).toMatchObject({ gameId, actions: [], round: '', hint: '' });
  expect(restored.players).toMatchObject([{ score: '0' }, { score: '0' }]);
  storage.tables(lib).matches[0] = match;
  expect(insights(lib, { action: 'chart', id: match.id }).chart).toMatchObject({
    average: 1800,
    samples: 0,
    turns: [0],
  });
});

it('uses safe defaults for legacy projections without all player totals, winner IDs or timed events', () => {
  const call = openSession();
  const members = addPlayers(call, 4);
  const { id } = call('create', { gameId: 'qwixx', members }).view.match;
  const game = storage.openLibrary(
    call('score', { action: 'score', id, values: { p0_blue: '4' } }).state,
  );
  const finished = storage.tables(game).matches[0]!;
  const snapshot = journal(game, finished).projection;
  const active = { ...finished, status: 'in_progress' as const };
  game.restored.set(active, { ...snapshot, status: active.status, totals: { [members[0]!]: 9 } });
  expect(summary(game, active, 'en').liveScores).toEqual([9, 0, 0, 0]);
  game.restored.set(finished, { ...snapshot, winnerIds: undefined });
  const { season } = insights(game, { action: 'season', gameId: 'qwixx' });
  expect(season!.rows.map((row) => row.wins)).toEqual([0, 0, 0, 0]);
  expect(insights(game, { action: 'balance', members }).groups!.flat().sort()).toEqual(
    [...members].sort(),
  );
  expect(createMatchList()(game, 'en').results).toHaveLength(1);
  expect(observed(game, new Map()).find((g) => g.id === 'qwixx')).toMatchObject({
    minutes: 15,
    samples: 0,
  });
});

it('keeps preferred compatible games first and skips Time’s Up for a team larger than the permitted group', () => {
  const call = openSession();
  const people = addPlayers(call, 13);
  const teams = [people.slice(0, 7), people.slice(7)].map(
    (members, i) => call('team', { name: 'Team ' + i, members }).savedId,
  );
  const lib = storage.openLibrary(call('favorite', { id: 'molkky' }).state);
  const list = suggestions(lib, teams, true, 60);
  expect(list[0]).toMatchObject({ id: 'molkky', minutes: 30 });
  expect(list.map((g) => g.id)).not.toContain('times-up');
});

it('ignores a stale later array entry when choosing the most recently played game', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const first = call('create', { gameId: 'darts', members }).view.match;
  call('create', { gameId: 'qwixx', members });
  call('resume', { id: first.id });
  expect(call('inspect').overview.latest.name).toBe(first.name);
});
