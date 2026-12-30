import { expect, it } from 'vitest';
import { nativeClient, openSession, addPlayers, type NativeClient } from '../fixtures/native';
import { cricketVersion } from '#lib/domain/games/cricket';
import { yamsVersion } from '#lib/domain/games/yams';

function presets(call: NativeClient, entries: [string, Record<string, unknown>, string?][]) {
  const data = JSON.parse(call('snapshot').export);
  const at = data.exportedAt;
  data.tables.gameVersions.push(cricketVersion(false, at), yamsVersion(true, at));
  const saved = entries.map(([gameId, options, name = 'Favorite'], i) => ({
    gameId,
    options,
    name,
    id: 'f' + i,
  }));
  return call('init', {
    state: JSON.stringify({
      version: 1,
      backup: JSON.stringify(data),
      preferences: { 'scoretrackrr.setup-presets.v1': JSON.stringify(saved) },
    }),
  });
}

it('previews the current lineup and frozen rules of a repeat without carrying over the cork', () => {
  const call = openSession();
  const members = addPlayers(call, ['Ana', 'Ben']);
  const { id } = call('create', {
    gameId: 'darts',
    members,
    values: { start: '101', doubleOut: 'true', cork: '2' },
  }).view.match;
  call('pause', { id });
  const { games, matches } = call('player', { id: members[0], name: 'Ada' }).view;
  const dart = games.find((game: { id: string }) => game.id === 'darts');
  expect(dart.quickId).toBe(id);
  expect(dart.quickSettings).toContain('X01 · 101');
  expect(dart.quickSettings).toContain('Double-out');
  expect(dart.quickSettings).not.toContain('Ben');
  expect(matches[0].participants).toContain('Ana');
  const next = call('create', { repeatId: dart.quickId }).view.matches[0];
  expect(dart.quickParticipants).toBe(next.participants);
  expect(dart.quickParticipants).toContain('Ada');
});

it('returns the exact saved participant when displayed names are identical', () => {
  const call = openSession();
  const ada = call('player', { name: 'Ada' }),
    other = call('player', { name: 'Ada' });
  expect(ada.savedId).toBe(ada.view.players[0].id);
  expect(other.savedId).toBe(other.view.players[1].id);
  const team = call('team', { name: 'Blue', members: [other.savedId, ada.savedId] });
  expect(team.savedId).toBe(team.view.teams[0].id);
  expect(call('player', { id: ada.savedId, name: 'Ann' }).savedId).toBe(ada.savedId);
  expect(call('team', { id: team.savedId, name: 'Navy', members: [ada.savedId] }).savedId).toBe(
    team.savedId,
  );
  expect(call('team', { name: '', members: [ada.savedId] }, false).savedId).toBeUndefined();
  expect(call('view').savedId).toBeUndefined();
});

it('matches the 6 qui surprend! player limit in setup, scoring and reload', () => {
  const call = openSession();
  const game = call('view').view.games.find((row: { id: string }) => row.id === '6-qui-prend');
  expect(game).toMatchObject({ max: 10, surprisesMax: 8 });
  const players = addPlayers(call, 10);
  const args = {
    gameId: game.id,
    values: { expansion: 'surprises' },
    members: players.slice(0, game.surprisesMax),
  };
  const previous = call('create', { gameId: game.id, members: players }).view.match;
  call('create', { ...args, members: players.slice(0, 9) }, false);
  for (const extra of ['passCards', 'variableRows'])
    call('create', { ...args, values: { ...args.values, [extra]: 'true' } }, false);
  expect(call('match', { id: previous.id }).view.match.status).toBe('in_progress');
  const started = call('create', args);
  const restored = nativeClient()('init', { state: started.state, matchId: started.view.match.id })
    .view.match;
  expect(restored.players).toHaveLength(8);
  expect(restored.actions[0].fields).toHaveLength(8);
});

it('recovers the last valid options and their own lineup, independently for each game', () => {
  const call = openSession();
  const ids = ['Ana', 'Ben', 'Cam', 'Dee'].map(
    (name) => call('player', { name }).view.players.at(-1).id,
  );
  const blue = call('team', { name: 'Blue', members: ids.slice(0, 2) }).view.teams[0].id;
  const red = call('team', { name: 'Red', members: ids.slice(2) }).view.teams[1].id;
  call('deletePlayer', { id: ids[1] });
  const reply = presets(call, [
    ['molkky', { mode: 'teams', teamIds: [red, 'gone', red, blue], playerIds: [ids[0]] }],
    ['petanque', { mode: 'individual', playerIds: ids.slice().reverse(), target: 11 }],
    [
      '6-qui-prend',
      { sixOptions: { expansion: 'jokers', passCards: true }, playerIds: [ids[3], ids[0]] },
    ],
    [
      '6-qui-prend',
      { sixOptions: { expansion: 'surprises', variableRows: true }, playerIds: [ids[2]] },
    ],
    [
      'darts',
      {
        mode: 'individual',
        matchMode: true,
        legsToWin: 3,
        legsFormat: 'bestOf',
        setsToWin: 2,
        cork: 2,
        playerIds: [ids[3], ids[0]],
      },
    ],
    ['darts', { matchMode: true, legsToWin: 8, setsToWin: 2 }],
    ['darts', { versionId: cricketVersion(false, '').id, mode: 'teams', teamIds: [red, blue] }],
    ['yams', { straightPreset: '25/30', fourKindFixed: true }],
    ['darts', { versionId: yamsVersion(true, '').id }],
  ]);
  const { setups, orders } = reply.migration;
  expect(setups.molkky).toEqual({ teams: 'true' });
  expect(orders.molkky).toEqual([red, blue]);
  expect(orders.petanque).toEqual([ids[3], ids[2], ids[0]]);
  expect(setups['6-qui-prend']).toMatchObject({ expansion: 'jokers', passCards: 'true' });
  expect(orders['6-qui-prend']).toEqual([ids[3], ids[0]]);
  expect(setups.darts).toMatchObject({ legs: 'bestOf3', sets: '2' });
  expect(setups.darts.cork).toBeUndefined();
  expect(orders.darts).toEqual([ids[3], ids[0]]);
  expect(setups.cricket).toMatchObject({ teams: 'true', cricketPoints: 'false' });
  expect(orders.cricket).toEqual([red, blue]);
  expect(setups.yams).toMatchObject({ smallStraight: '25', fixedFourKind: 'true' });
  expect(
    call('create', { gameId: 'molkky', members: orders.molkky, teams: true }).view.match.players[0]
      .id,
  ).toBe(red);
  expect(nativeClient()('init', { state: reply.state }).migration).toBeUndefined();
});

it('skips one damaged favorite without losing the others or restoring stale lineups', () => {
  const call = openSession();
  const id = call('player', { name: 'Dee' }).view.players[0].id;
  const {
    migration: { setups, orders },
  } = presets(call, [
    ['yams', { playerIds: [id], straightPreset: '25/30' }],
    ['petanque', { target: 13 }, ''],
    ['times-up', { durationSeconds: 75, cardCount: 22 }],
    ['yams', { straightPreset: 'custom', smallStraight: 27, largeStraight: 39 }],
    ['421', { playerIds: [id] }],
  ]);
  expect(setups.yams).toMatchObject({ smallStraight: '27', largeStraight: '39' });
  expect(orders.yams ?? []).toEqual([]);
  expect(setups['times-up']).toMatchObject({ durationSeconds: '75', cardCount: '22' });
  expect(setups.petanque).toBeUndefined();
  expect(setups['421']).toBeUndefined();
});

it('limits migrated lineups after removing duplicates and rejects malformed replacement rules', () => {
  const call = openSession();
  const ids = addPlayers(call, 10);
  const playerIds = ['missing', ids[0], ...ids];
  const {
    migration: { setups, orders },
  } = presets(call, [
    ['6-qui-prend', { sixOptions: { expansion: 'surprises' }, playerIds }],
    ['6-qui-prend', { mode: 'teams', teamIds: ['missing'] }],
    ['darts', { matchMode: true, legsToWin: 2, playerIds }],
    ['darts', { matchMode: true, legsToWin: 'bad' }],
    ['darts', { matchMode: true, legsToWin: 3, legsFormat: 'bad' }],
  ]);
  expect(setups['6-qui-prend'].expansion).toBe('surprises');
  expect(orders['6-qui-prend']).toEqual(ids.slice(0, 8));
  expect(setups.darts.legs).toBe('2');
  expect(orders.darts).toEqual(ids.slice(0, 2));
});
