import { expect, it, vi } from 'vitest';
import { openDatabase } from '../fixtures/database';
import { BackupRepository, parseBackup, validateBackup } from '#lib/storage/backup';
import { demoMatchIds, seedDemoData } from '#lib/development/demo';
import { nativeClient, openSession } from '../fixtures/native';

function roster() {
  const call = openSession('fr');
  const first = call('player', {
    name: 'Ada',
    email: 'Ada@example.org',
    photo: 'data:image/jpeg;base64,QQ==',
  });
  const second = call('player', { name: 'Zoé 🎲' });
  const members: string[] = second.view.players.map((p: { id: string }) => p.id);
  return { call, members, first };
}

it('opens every 0.2 recovery match, replays its complete history and round-trips its cloud snapshot', async () => {
  const db = openDatabase();
  await seedDemoData(db);
  const backup = await new BackupRepository(db).export(new Date().toISOString());
  const state = JSON.stringify({
    version: 1,
    backup,
    language: 'fr',
    deviceId: 'old-device',
    preferences: { 'scoretrackrr.darts-sound': 'false' },
  });
  const call = nativeClient('fr');
  const restored = call('init', { state });
  expect(restored.view.games).toHaveLength(32);
  expect(restored.view.matches).toHaveLength(demoMatchIds.length);
  expect(restored.view.teams).toHaveLength(3);
  expect(JSON.parse(restored.state)).toMatchObject({
    deviceId: 'old-device',
    version: 3,
    language: 'fr',
  });
  for (const id of demoMatchIds) {
    const { match } = call('match', { id }).view;
    const actions = await db.scoreEvents.where('matchId').equals(id).sortBy('sequence');
    const rows = [...match.history.entries];
    for (let page = 1; page < match.history.pages; page++) {
      rows.push(...call('history', { id, revision: match.revision, page }).history.entries);
    }
    expect(match.history.total).toBe(actions.length);
    expect(rows.map(({ sequence, timestamp }) => [sequence, timestamp])).toEqual(
      actions.reverse().map(({ sequence, timestamp }) => [sequence, timestamp]),
    );
    expect(match.players.length).toBeGreaterThan(0);
  }
  const next = nativeClient('fr');
  expect(next('init', { state: restored.state }).view.matches).toEqual(restored.view.matches);
  const data = call('export').export;
  const tablet = openSession('fr');
  expect(tablet('replace', { data }).view.matches).toEqual(restored.view.matches);
  expect(tablet('export').export).toEqual(data);
  expect(next('view', { lang: 'en' }).view.games).not.toEqual(restored.view.games);
});

it('syncs the darts practice favorite without adding a competitive game or a match', () => {
  const phone = openSession('fr');
  const { dartsPractice, games } = phone('view').view;
  expect(dartsPractice).toMatchObject({
    id: 'darts-practice',
    name: 'Entraînement fléchettes',
    favorite: false,
  });
  const { id } = dartsPractice;
  expect(games).not.toContainEqual(expect.objectContaining({ id }));
  const { state } = phone('favorite', { id });
  const restarted = nativeClient('fr');
  expect(restarted('init', { state }).view.dartsPractice.favorite).toBe(true);
  const data = restarted('snapshot').export;
  const tablet = openSession();
  expect(tablet('inspect', { data }).overview).toMatchObject({ favorites: 1, matches: 0 });
  expect(tablet('replace', { data }).view.dartsPractice).toMatchObject({
    id,
    name: 'Darts practice',
    favorite: true,
  });
  expect(tablet('favorite', { id }).view.dartsPractice.favorite).toBe(false);
  expect(tablet('inspect').overview.favorites).toBe(0);
});

it('commits a score and undo atomically, supports rematches and keeps snapshots after profile removal', () => {
  const { call, members } = roster();
  expect(call('view').view.players[0].email).toBe('ada@example.org');
  const favorite = call('favorite', { id: 'petanque' }).view.games.find(
    (g: { id: string }) => g.id === 'petanque',
  );
  expect(favorite.favorite).toBe(true);
  const { id } = call('create', { gameId: 'petanque', members, values: { target: '11' } }).view
    .match;
  const score = { id, action: 'points', values: { side: members[0], points: '3' } };
  const recorded = call('score', score);
  expect(recorded.view.match.players[0].score).toBe('3');
  const audience = recorded.view.match.audience;
  expect(audience.players[0]).toMatchObject({ progress: 3 / 11, secondary: 'Encore 8 points' });
  expect(audience.headline).toContain('Ada');
  expect(JSON.stringify(audience)).not.toMatch(/data:image|example\.org|avatar|photo/);
  const before = call('export').export;
  call('score', { ...score, values: { side: members[0], points: '7' } }, false);
  expect(call('export').export).toEqual(before);
  expect(call('undo', { id }).view.match.players[0].score).toBe('0');
  call('pause', { id });
  call('score', score, false);
  call('resume', { id });
  for (let n = 0; n < 3; n++) call('score', score);
  const won = call('score', score);
  expect(won.view.match).toMatchObject({ status: 'finished', actions: [] });
  expect(won.view.stats).toMatchObject([
    { wins: 1, losses: 0, opponents: [{ name: 'Zoé 🎲', wins: 1, played: 1 }] },
    { wins: 0, losses: 1 },
  ]);
  expect(won.view.match.options).toContain('11');
  expect(won.view.match.history.entries[0].label).toContain('Ada : +3');
  expect(call('match', { id, lang: 'en' }).view.match.history.entries[0].label).toContain(
    'Ada: +3',
  );
  const next = call('rematch', { id });
  expect(next.view.match.players[0].id).toBe(members[1]);
  call('cancel', { id: next.view.match.id });
  call('resume', { id: next.view.match.id }, false);
  call('deleteMatch', { id: next.view.match.id });
  call('deletePlayer', { id: members[0] });
  const data = parseBackup(call('export').export);
  validateBackup(data);
  expect(data.tables.matches).toHaveLength(1);
  expect(data.tables.matches[0]?.playersSnapshot).toMatchObject([
    { displayName: 'Ada', avatarImage: 'data:image/jpeg;base64,QQ==' },
    { displayName: 'Zoé 🎲' },
  ]);
  expect(JSON.stringify(data.tables.matches)).not.toContain('example.org');
});

it('only enables undo for a live match with an unsuperseded score, even after resuming', () => {
  const { call, members } = roster();
  const match = call('create', { gameId: 'petanque', members }).view.match;
  const { id } = match;
  const entry = { id, action: 'points', values: { side: members[0], points: '2' } };
  expect(match.canUndo).toBe(false);
  call('undo', { id }, false);
  expect(call('score', entry).view.match.canUndo).toBe(true);
  call('score', entry);
  call('pause', { id });
  expect(call('match', { id }).view.match.canUndo).toBe(false);
  call('undo', { id }, false);
  expect(call('resume', { id }).view.match.canUndo).toBe(true);
  expect(call('undo', { id }).view.match.canUndo).toBe(true);
  expect(call('undo', { id }).view.match.canUndo).toBe(false);
  call('undo', { id }, false);
  call('score', entry);
  expect(call('cancel', { id }).view.match.canUndo).toBe(false);
  call('undo', { id }, false);
});

it('does not reopen a finished match on a stale undo request while a new one is active', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: 'petanque', members, values: { target: '11' } }).view
    .match;
  for (let n = 0; n < 4; n++)
    call('score', { id, action: 'points', values: { side: members[0], points: '3' } });
  const active = call('rematch', { id }).view.match;
  call('undo', { id }, false);
  expect(call('match', { id }).view.match).toMatchObject({ status: 'finished', canUndo: false });
  expect(
    call('view').view.matches.filter((m: { status: string }) => m.status === 'in_progress'),
  ).toMatchObject([{ id: active.id }]);
});

it('lists a newly started game ahead of the game automatically paused at the same instant', () => {
  const { call, members } = roster();
  const first = call('create', { gameId: 'petanque', members }).view.match;
  const next = call('create', { gameId: 'yams', members }).view;
  expect(next.matches).toMatchObject([
    { id: next.match.id, status: 'in_progress' },
    { id: first.id, status: 'paused' },
  ]);
});

it('refreshes match labels and standings after a language change and a cloud replacement with the same IDs', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: '6-qui-prend', members }).view.match;
  const before = call('score', { id, action: 'penalties', values: { p0: '66', p1: '0' } }).view;
  expect(before.results[0].gameName).toBe('6 qui prend !');
  const english = call('view', { lang: 'en' }).view;
  expect(english.matches[0].name).toBe('6 nimmt!');
  expect(english.results[0].gameName).toBe('6 nimmt!');
  const data = JSON.parse(call('export').export);
  data.tables.matches[0].playersSnapshot[0].displayName = 'Updated';
  const restored = call('replace', { data: JSON.stringify(data) }).view;
  expect(restored.matches[0].summary).toContain('Updated 66');
  expect(restored.results[0].players[0].name).toBe('Updated');
  expect(restored.stats).toContainEqual(expect.objectContaining({ name: 'Updated', losses: 1 }));
});

it('keeps the physical change-button lock specific to each paused match', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: 'darts', members }).view.match;
  const next = call('create', { gameId: 'darts', members }).view.match;
  call('board', { id: next.id, frame: '3.4@3.4@3.4@' });
  expect(call('resume', { id }).view.match.pendingOwner).toBeUndefined();
  const state = call('board', { id, frame: '3.4@3.4@3.4@' }).state;
  call('init', { state });
  expect(call('resume', { id: next.id }).view.match.pendingOwner).toBe(members[0]);
  expect(call('board', { id: next.id, frame: '3.4@' }).state).toBeUndefined();
  expect(call('board', { id: next.id, frame: 'BTN@' }).view.match.players[1].active).toBe(true);
  expect(call('resume', { id }).view.match.pendingOwner).toBe(members[0]);
});

it('keeps teams valid during member changes and rejects duplicates and unknown players', () => {
  const { call, members } = roster();
  call('team', { name: 'Blue', members: [...members, members[0]] }, false);
  call('team', { name: 'Blue', members: ['missing'] }, false);
  const { id } = call('team', { name: 'Blue', members }).view.teams[0];
  call('team', { id, name: 'Green', members: [...members].reverse() });
  expect(call('deletePlayer', { id: members[1] }).view.teams[0].members).toEqual([members[0]]);
  expect(call('deleteTeam', { id }).view.teams).toEqual([]);
  call('create', { gameId: 'darts', members }, false);
  validateBackup(parseBackup(call('export').export));
});

it('preserves the synchronized snapshot when saving identical profiles and teams', () => {
  const { call, members } = roster();
  const { savedId: teamId } = call('team', { name: 'Blue', members });
  const source = call('snapshot').export;
  const tablet = openSession('fr');
  tablet('replace', { data: source });
  const profile = {
    id: members[0],
    name: ' Ada ',
    email: 'ADA@example.org',
    photo: 'data:image/jpeg;base64,QQ==',
    avatar: 'photo',
  };
  const player = tablet('player', profile);
  expect(player.savedId).toBe(members[0]);
  expect(player.state).toBeUndefined();
  const team = tablet('team', { id: teamId, name: ' Blue ', members });
  expect(team.savedId).toBe(teamId);
  expect(team.state).toBeUndefined();
  expect(tablet('snapshot').export).toEqual(source);

  const reordered = [...members].reverse();
  tablet('team', { id: teamId, name: 'Blue', members: reordered });
  const photo = 'data:image/jpeg;base64,Qg==';
  const edited = tablet('player', { ...profile, photo });
  const reopened = nativeClient('fr')('init', { state: edited.state }).view;
  expect(reopened.teams[0].members).toEqual(reordered);
  expect(reopened.players[0].photo).toBe(photo);
});

it('does not export another change for a repeated deletion', () => {
  const { call, members } = roster();
  const { savedId: id } = call('team', { name: 'Blue', members });
  call('deleteTeam', { id });
  call('deletePlayer', { id: members[0] });
  const original = call('snapshot').export;
  expect(call('deleteTeam', { id }).state).toBeUndefined();
  expect(call('deletePlayers', { members: [members[0]] }).state).toBeUndefined();
  expect(call('snapshot').export).toEqual(original);
  call('deletePlayers', { members });
  expect(call('view').view.players).toEqual([]);
});

it('retires only the pending legacy transfer of the match being resumed', () => {
  const { call, members } = roster();
  const create = () => call('create', { gameId: 'molkky', members }).view.match.id;
  const first = create();
  const second = create();
  call('pause', { id: second });
  const data = JSON.parse(call('snapshot').export);
  const [a, b] = data.tables.matches;
  const owner = { playerId: members[1], deviceId: 'tablet', epoch: 1 };
  data.tables.scoreEvents.push({
    id: 'old-event',
    matchId: second,
    sequence: ++b.version,
    timestamp: data.exportedAt,
    commandId: 'old-command',
    deviceId: 'phone',
    actorPlayerId: members[0],
    payload: {
      journalVersion: 1,
      action: { type: 'authority_transfer', ...owner, transferId: 'previous' },
    },
  });
  const prepared = { state: 'prepared', targetSessionId: 'session' };
  const pending = {
    ...prepared,
    ...owner,
    matchId: second,
    baseVersion: b.version,
    targetPlayerId: members[0],
    transferId: 'transfer-b',
  };
  data.tables.matchAuthorities = [
    {
      ...prepared,
      matchId: first,
      baseVersion: a.version,
      playerId: members[0],
      deviceId: 'phone',
      epoch: 0,
      targetPlayerId: members[1],
      transferId: 'transfer-a',
    },
    pending,
  ];
  const backup = JSON.stringify(data);
  call('replace', { data: JSON.stringify({ version: 2, presets: [], backup }) });
  expect(call('snapshot').export).toEqual(backup);
  const restored = nativeClient('fr');
  restored('init', { state: call('resume', { id: first }).state });
  expect(JSON.parse(restored('snapshot').export).tables.matchAuthorities).toEqual([pending]);
  restored('resume', { id: second });
  restored('pause', { id: second });
  const snapshot = restored('snapshot').export;
  expect(JSON.parse(snapshot).tables.matchAuthorities).toEqual([
    { matchId: second, ...owner, state: 'active' },
  ]);
  const other = openSession('fr');
  other('replace', { data: snapshot });
  expect(other('snapshot').export).toEqual(snapshot);
});

it('sends a stable cloud snapshot without returning the screens or changing the session', () => {
  const call = nativeClient('fr');
  call('snapshot', {}, false);
  const { first } = roster();
  const local = JSON.parse(first.state);
  const data = JSON.parse(local.backup);
  data.tables.deviceSettings.push({ key: 'theme', value: 'dark' });
  local.backup = JSON.stringify(data);
  local.preferences = { sound: false };
  const initial = call('init', { state: JSON.stringify(local) });
  const result = call('snapshot');
  expect(result).toEqual({ ok: true, export: call('export').export });
  expect(JSON.parse(result.export).tables.deviceSettings).toEqual([]);
  expect(call('snapshot', { lang: 'en' })).toEqual(result);
  expect(call('view').view).toEqual(initial.view);
  const updated = call('favorite', { id: 'molkky' });
  expect(call('snapshot').export).not.toEqual(result.export);
  call('replace', { data: updated.state }, false);
  const replaced = call('replace', { data: result.export });
  const restored = JSON.parse(replaced.state);
  expect(restored).toMatchObject({ deviceId: local.deviceId, preferences: local.preferences });
  expect(JSON.parse(restored.backup).tables.deviceSettings).toEqual(data.tables.deviceSettings);
  expect(call('snapshot')).toEqual(result);
});

it('refuses accidental empty legacy copies but accepts an explicit deletion and native sync', () => {
  const { call } = roster();
  const original = call('export').export;
  const empty = openSession('fr');
  const backup = empty('export').export;
  const preset = { id: '1', name: 'Example', gameId: 'petanque', options: { target: 11 } };
  const legacy = { version: 2, presets: [], backup };
  for (const data of [
    legacy,
    { ...legacy, presets: [preset] },
    { ...legacy, version: 1, cleared: true },
    { ...legacy, backup: original, presets: [{}] },
    { ...legacy, backup: original, cleared: true },
  ]) {
    call('replace', { data: JSON.stringify(data) }, false);
    expect(call('export').export).toEqual(original);
  }
  expect(
    call('replace', { data: JSON.stringify({ ...legacy, cleared: true }) }).view.players,
  ).toEqual([]);
  call('replace', {
    data: JSON.stringify({ ...legacy, version: 1, backup: original, presets: [preset] }),
  });
  expect(call('export').export).toEqual(original);
  expect(call('replace', { data: backup }).view.players).toEqual([]);
});

it('uses the original team order after migration when memberships were stored out of order', () => {
  const { call, members } = roster();
  call('player', { name: 'Cara' });
  const players = call('player', { name: 'Drew' }).view.players;
  const blue = [...members].sort();
  const red = players
    .slice(2)
    .map((player: { id: string }) => player.id)
    .sort()
    .reverse();
  call('team', { name: 'Blue', members: [...blue].reverse() });
  call('team', { name: 'Red', members: red });
  const data = JSON.parse(call('export').export);
  delete data.tables.teams[0].memberOrder;
  const migrated = call('replace', { data: JSON.stringify(data) });
  const teams = call('init', { state: migrated.state }).view.teams;
  expect(teams[0].members).toEqual(blue);
  expect(teams[1].members).toEqual(red);
  const result = call('create', {
    gameId: 'times-up',
    teams: true,
    members: teams.map((team: { id: string }) => team.id),
  });
  const nameOf = (id: string) => players.find((p: { id: string }) => p.id === id).name;
  expect(result.view.match.players).toMatchObject([
    { member: nameOf(blue[0]!), memberNames: blue.map(nameOf) },
    { memberNames: red.map(nameOf) },
  ]);
});

it('rejects legacy manual imports, corrupt cloud data and replacement during a game', () => {
  const { call, members, first } = roster();
  const data = JSON.parse(first.state).backup;
  call('player', { id: members[0], name: 'Changed' });
  const before = call('export').export;
  call('import', { data: before }, false);
  call('import', { data }, false);
  call('init', { state: '{' }, false);
  call('replace', { data: '{}' }, false);
  call('replace', {}, false);
  expect(call('export').export).toBe(before);
  const { id } = call('create', { gameId: 'molkky', members }).view.match;
  call('replace', { data }, false);
  call('pause', { id });
  const cloud = JSON.stringify({ version: 2, backup: data, presets: [] });
  const restored = call('replace', { data: cloud });
  expect(restored.view.players).toMatchObject([{ name: 'Ada' }]);
  expect(nativeClient('fr')('init', { state: restored.state }).view).toEqual(restored.view);
});

it('processes real GranBoard frames, gates the next throw on the button and unlocks after undo', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: 'darts', members }).view.match;
  const board = (frame: string) => call('board', { id, frame });
  expect(board('READY').boardWrites[0]).toHaveLength(20);
  expect(board('3.4@')).toMatchObject({
    sound: 'triple',
    view: { match: { players: [{ score: '241' }, { score: '301' }] } },
  });
  expect(board('3.6@').sound).toBe('double');
  expect(board('OUT@').sound).toBe('miss');
  expect(board('3.3@').state).toBeUndefined();
  call('undo', { id });
  expect(board('8.0@').sound).toBe('bull');
  expect(board('BTN@').sound).toBe('next');
  expect(board('4.0@').sound).toBe('doubleBull');
  expect(board('BTN@').view.match.players[0].active).toBe(true);
  const restarted = nativeClient('fr');
  expect(restarted('init', { state: board('3.3@').state }).view.matches).toHaveLength(1);
  const cricket = call('create', { gameId: 'cricket', members }).view.match;
  expect(call('board', { id: cricket.id, frame: '3.4@' }).view.match.players[0].detail).toContain(
    '20×3',
  );
  call('board', { id, frame: 'OUT@' }, false);
});

it('pauses a running timer when starting a different game', () => {
  const { call, members } = roster();
  const { view } = call('player', { name: 'Aya' });
  const last = call('player', { name: 'Ben' }).view.players[3];
  call('team', { name: 'Blue', members });
  const teams = call('team', { name: 'Green', members: [view.players[2].id, last.id] }).view.teams;
  const { id } = call('create', {
    gameId: 'times-up',
    teams: true,
    members: teams.map((t: { id: string }) => t.id),
  }).view.match;
  expect(call('score', { id, action: 'startTimer' }).view.match.timer).toBeGreaterThan(0);
  call('create', { gameId: 'darts', members });
  const resumed = call('resume', { id }).view.match;
  expect(resumed.timer).toBeUndefined();
  expect(resumed.actions).toContainEqual(expect.objectContaining({ id: 'startTimer' }));
});

it('accepts a board button between legs and keeps the connection usable through the deciding leg', () => {
  const { call, members } = roster();
  const { id } = call('create', {
    gameId: 'darts',
    members,
    values: { start: '101', legs: 'bestOf2' },
  }).view.match;
  const frame = (frame: string) => call('board', { id, frame });
  expect(frame('3.4@3.6@2.3@').sound).toBe('legWin');
  expect(frame('3.4@').state).toBeUndefined();
  expect(frame('BTN@').view.match.players[1]).toMatchObject({ active: true, score: '101' });
  expect(frame('3.4@3.4@').sound).toBe('bust');
  frame('BTN@');
  expect(frame('3.4@3.6@2.3@')).toMatchObject({
    sound: 'win',
    view: { match: { status: 'finished' } },
  });
});

it('rejects a write beyond the recovery table limit without committing an unreadable library', () => {
  const call = openSession('fr');
  const data = JSON.parse(call('export').export);
  const player = {
    displayName: 'A',
    avatar: 'initials',
    color: '#123456',
    createdAt: data.exportedAt,
    updatedAt: data.exportedAt,
    revision: 1,
  };
  data.tables.players = Array.from({ length: 50000 }, (_, i) => ({ ...player, id: 'p' + i }));
  call('init', { state: JSON.stringify(data) });
  const blocked = call('player', { name: 'Over limit' }, false);
  expect(blocked.error).toContain('volumineuse');
  expect(call('view').view.players).toHaveLength(50000);
}, 20000);

it('retains the physical change-button lock across a relaunch and ignores switch bounce', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: 'darts', members }).view.match;
  const { state, view } = call('board', { id, frame: '3.4@3.4@3.4@' });
  expect(view.match.pendingOwner).toBe(members[0]);
  expect(view.match.waitForButton).toContain('bouton');
  const next = nativeClient('fr');
  next('init', { state });
  expect(next('board', { id, frame: '3.3@' }).state).toBeUndefined();
  const released = next('board', { id, frame: 'BTN@BTN@' });
  expect(released.view.match.pendingOwner).toBeUndefined();
  expect(released.view.match.players[1].active).toBe(true);
  expect(released.view.match.history.entries).toHaveLength(4);
  const restarted = nativeClient('fr');
  restarted('init', { state: released.state });
  expect(restarted('board', { id, frame: '3.3@' }).view.match.players[1].score).toBe('281');
});

it('recovers the latest usable setup per game without bringing stale roster IDs into a new match', () => {
  const { call, members } = roster();
  call('create', { gameId: 'darts', members, values: { doubleOut: 'true' } });
  const data = JSON.parse(call('export').export);
  data.tables.deviceSettings.push({ key: 'theme', value: 'dark' });
  const presets = [
    ['petanque', { mode: 'teams', target: 11, boulesPerPlayer: 2, teamIds: ['gone'] }],
    ['petanque', { target: 100 }],
    ['yams', { straightPreset: '25/30', fourKindFixed: true }],
    ['6-qui-prend', { sixOptions: { expansion: 'jokers', variableRows: true } }],
    ['skull-king', { skullOptions: { scoring: 'rascal', loot: true } }],
    [
      'darts',
      {
        versionId: data.tables.gameVersions[0].id,
        matchMode: true,
        x01Start: 501,
        legsFormat: 'bestOf',
        legsToWin: 3,
      },
    ],
    ['times-up', { durationSeconds: 40, cardCount: 30 }],
    ['unknown', { secret: 'ignored' }],
  ].map(([gameId, options], i) => ({ gameId, options, id: String(i), name: 'Example' }));
  const state = JSON.stringify({
    version: 1,
    backup: JSON.stringify(data),
    preferences: { 'scoretrackrr.setup-presets.v1': JSON.stringify(presets) },
  });
  const migrated = nativeClient('fr')('init', { state });
  expect(migrated.migration.theme).toBe('dark');
  const choices = migrated.migration.setups;
  expect(choices.petanque).toEqual({ teams: 'true', target: '11', boulesPerPlayer: '2' });
  expect(choices.yams).toMatchObject({
    smallStraight: '25',
    largeStraight: '30',
    fixedFourKind: 'true',
  });
  expect(choices.darts).toMatchObject({ start: '501', doubleOut: 'true', legs: 'bestOf3' });
  expect(choices['times-up']).toMatchObject({
    teams: 'true',
    cardCount: '30',
    durationSeconds: '40',
  });
  expect(choices['skull-king']).toMatchObject({ loot: 'true', rascal: 'true' });
  expect(choices['6-qui-prend']).toMatchObject({ expansion: 'jokers' });
  expect(choices.unknown).toBeUndefined();
  expect(nativeClient('fr')('init', { state: migrated.state }).migration).toBeUndefined();
});

it('previews scores without recording a turn and keeps the game dashboard aligned with history', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: 'petanque', members, values: { target: '11' } }).view
    .match;
  const entry = { id, action: 'points', values: { side: members[0], points: '3' } };
  const initial = call('export').export;
  expect(call('preview', entry)).toEqual({ ok: true, preview: 'Ada 3 · Zoé 🎲 0' });
  call('preview', { ...entry, values: { side: members[1], points: '99' } }, false);
  expect(call('export').export).toEqual(initial);
  const score = call('score', entry).view.match;
  expect(score.players[0].progress).toBeCloseTo(3 / 11);
  expect(score.history.entries.map((row: { timestamp: string }) => row.timestamp)).toEqual(
    JSON.parse(call('snapshot').export)
      .tables.scoreEvents.map((e: { timestamp: string }) => e.timestamp)
      .reverse(),
  );
  expect(score.tags).toContainEqual(expect.stringContaining('11'));
  for (let n = 0; n < 2; n++) call('score', entry);
  const view = call('score', entry).view;
  expect(view.results).toMatchObject([
    { gameId: 'petanque', players: [{ outcome: 'wins' }, { outcome: 'losses' }] },
  ]);
  expect(view.byGame.petanque.stats[0]).toMatchObject({ name: 'Ada', recent: ['wins'] });
  expect(view.match.players[0]).toMatchObject({ winner: true, progress: 1 });
  expect(call('deleteMatch', { id }).view.byGame).toEqual({});
});

it.each(['fr', 'en'])(
  'keeps darts settings in one place in the %s match view and history',
  (lang) => {
    const { call, members } = roster();
    for (const gameId of ['darts', 'cricket']) {
      const values = gameId === 'darts' ? { start: '501', doubleOut: 'true' } : {};
      const { match, matches } = call('create', { gameId, members, values, lang }).view;
      const record = matches.find((item: { id: string }) => item.id === match.id);
      expect(record.tags).toEqual(match.tags);
      expect(match.name).toBe(gameId === 'darts' ? 'X01 · 501' : 'Cricket');
      expect(match.options).not.toContain(match.name);
      expect(match.tags).toHaveLength(3);
      const scoring =
        gameId === 'darts'
          ? lang === 'fr'
            ? 'Sortie double'
            : 'Double-out'
          : lang === 'fr'
            ? 'Points classiques'
            : 'Standard scoring';
      expect(match.tags).toContain(scoring);
      expect(match.hint).toBe('');
      const hit = call('score', {
        id: match.id,
        lang,
        action: 'dart',
        values: { sector: '20', multiplier: '3' },
      }).view.match;
      expect(hit.tags).toEqual(record.tags);
      expect(hit.hint).toBe('');
      expect(hit.dartsThrown).toEqual(['T20']);
    }
  },
);

it('pages X01 finish routes without moving the turn and exposes the correct scorecard for each game', () => {
  const { call, members } = roster();
  const first = call('create', { gameId: 'darts', members, values: { start: '101' } }).view.match;
  const id = first.id;
  expect(first.checkouts).toHaveLength(6);
  const page = call('match', { id, checkoutPage: 1 }).view.match;
  expect(page.checkoutPage).toBe(1);
  expect(page.checkouts).not.toEqual(first.checkouts);
  expect(first.bestCheckout).toEqual(first.checkouts[0]);
  expect(page.bestCheckout).toEqual(first.bestCheckout);
  expect(page.audience.context).toEqual(first.audience.context);
  expect(call('match', { id, checkoutPage: 999999 }).view.match.checkoutPage).toBe(0);
  expect(call('board', { id, frame: '3.4@' }).view.match).toMatchObject({
    visit: 1,
    dartsThrown: ['T20'],
    checkoutPage: 0,
  });
  const cricket = call('create', { gameId: 'cricket', members }).view.match;
  expect(call('board', { id: cricket.id, frame: '3.4@' }).view.match.players[0].marks).toEqual([
    3, 0, 0, 0, 0, 0, 0,
  ]);
  const yams = call('create', { gameId: 'yams', members }).view.match;
  expect(yams.categories).toHaveLength(13);
  expect(yams.players[0].grid).toEqual(Array(13).fill(null));
});

it('saves player colors and symbols, validates a complete draw and deletes a selection atomically', () => {
  const { call, members } = roster();
  const player = call('player', {
    name: 'Sam',
    avatar: 'star',
    color: '#AB1122',
  }).view.players.at(-1);
  expect(player).toMatchObject({ avatar: 'star', color: '#ab1122' });
  expect(player.email).toBeUndefined();
  const other = call('player', { name: 'Eli' }).view.players.at(-1);
  const one = { name: 'Red', color: '#aabbcc', members };
  const two = { name: 'Blue', members: [player.id, other.id] };
  call('createTeams', { groups: [one, { ...two, members: [members[0], player.id] }] }, false);
  call('createTeams', { groups: [one, { ...two, name: '' }] }, false);
  expect(call('view').view.teams).toEqual([]);
  const teams = call('createTeams', { groups: [one, two] }).view.teams;
  expect(teams[0]).toMatchObject(one);
  const match = call('create', {
    gameId: 'petanque',
    teams: true,
    members: teams.map((team: { id: string }) => team.id),
  }).view.match;
  expect(match.playerNames).toContain('Sam');
  call('deletePlayers', { members: [player.id, 'not-a-person'] }, false);
  expect(call('view').view.players).toHaveLength(4);
  const view = call('deletePlayers', { members: two.members }).view;
  expect(view.players).toHaveLength(2);
  expect(view.teams).toEqual([teams[0]]);
  expect(view.matches[0].playerNames).toContain('Sam');
});

it('rejects late scores, previews and undos without changing a following turn', () => {
  const { call, members } = roster();
  const first = call('create', { gameId: 'molkky', members }).view.match;
  const { id, entryRevision } = first;
  const score = { id, entryRevision, action: 'score', values: { points: '4' } };
  const initial = call('preview', score);
  expect(initial.preview).toBeTruthy();
  const next = call('score', score).view.match;
  const saved = call('export').export;
  for (const op of ['score', 'preview']) {
    expect(call(op, score, false).error).toMatch(/partie/);
  }
  call('undo', { id, revision: first.revision }, false);
  expect(call('export').export).toEqual(saved);
  const corrected = call('undo', { id, revision: next.revision }).view.match;
  expect(corrected.players.map((p: { score: string }) => p.score)).toEqual(['0', '0']);
  call('score', score, false);
  const updated = call('score', { ...score, entryRevision: corrected.entryRevision }).view.match;
  expect(updated.players[0].score).toBe('4');
});

it('keeps form identity across language changes but distinguishes two branches of the same match', ({
  onTestFinished,
}) => {
  // Even identical input at the same instant must give each branch its own revision.
  vi.useFakeTimers({ toFake: ['Date'] });
  onTestFinished(() => {
    vi.useRealTimers();
  });
  const { call, members } = roster();
  const game = call('create', { gameId: 'darts', members });
  const { id } = game.view.match;
  const after = call('board', { id, frame: 'OUT@' }).view.match;
  expect(after.entryRevision).toEqual(expect.any(String));
  expect(call('match', { id, lang: 'en' }).view.match.entryRevision).toBe(after.entryRevision);
  const other = nativeClient('fr');
  other('init', { state: game.state });
  const branch = other('board', { id, frame: 'OUT@' });
  expect(branch.view.match.history).toEqual(after.history);
  expect(branch.view.match.entryRevision).not.toEqual(after.entryRevision);
  expect(
    nativeClient('fr')('init', { state: branch.state, matchId: id }).view.match.entryRevision,
  ).toBe(branch.view.match.entryRevision);
  other('undo', { id, revision: after.revision }, false);
});

it('keeps the card draft while only the clock changes and retires it at reset, handoff and undo', () => {
  const { call, members } = roster();
  const extra = ['Mia', 'Tom'].map(
    (name) =>
      call('player', { name }).view.players.find((p: { name: string }) => p.name === name).id,
  );
  call('team', { name: 'Blue', members });
  const { teams } = call('team', { name: 'Green', members: extra }).view;
  const { id } = call('create', {
    gameId: 'times-up',
    teams: true,
    members: teams.map((t: { id: string }) => t.id),
  }).view.match;
  const clock = (action: string) => call('score', { id, action }).view.match;
  const started = clock('startTimer');
  const paused = clock('pauseTimer');
  expect(paused.entryRevision).toBe(started.entryRevision);
  expect(paused.revision).not.toBe(started.revision);
  expect(clock('startTimer').entryRevision).toBe(started.entryRevision);
  const reset = clock('resetTimer');
  expect(reset.entryRevision).not.toBe(started.entryRevision);
  const { entryRevision } = clock('startTimer');
  const score = { id, entryRevision, action: 'score', values: { points: '0' } };
  const next = call('score', score).view.match;
  expect(next.entryRevision).not.toBe(entryRevision);
  const restored = call('undo', { id, revision: next.revision }).view.match;
  expect(restored.entryRevision).not.toBe(entryRevision);
  call('score', score, false);
});

it('restores a Skull King duel after a ghost trick and lets the second player correct it', () => {
  const { call, members } = roster();
  const { id } = call('create', { gameId: 'skull-king', members }).view.match;
  call('score', { id, action: 'bids', values: { p0: '0', p1: '0' } });
  call('score', { id, action: 'result', values: { won: '0' } });
  const saved = call('score', { id, action: 'result', values: { won: '0' } });
  const reopened = nativeClient('fr');
  reopened('init', { state: saved.state });
  const match = reopened('match', { id }).view.match;
  expect(match.hint).toContain('Barbe Grise');
  expect(match.players.map((row: { score: string }) => row.score)).toEqual(['10', '10']);
  const correction = reopened('undo', { id }).view.match;
  expect(correction.actions[0].fields[0]).toMatchObject({ id: 'won', min: 0, max: 1 });
  const corrected = reopened('score', { id, action: 'result', values: { won: '1' } }).view.match;
  expect(corrected.players.map((row: { score: string }) => row.score)).toEqual(['10', '-10']);
  expect(corrected.hint).not.toContain('Barbe Grise');
  expect(reopened('score', { id, action: 'nextRound' }).view.match.actions[0].fields).toHaveLength(
    2,
  );
});

it.each([
  ['6-qui-prend', 'penalties', ['4', '2', '7'], 'nextRound'],
  ['skull-king', 'bids', ['1', '0', '1'], 'result'],
] as const)(
  'reopens the entire %s submission with the original values after a restart',
  (gameId, action, original, next) => {
    const { call, members } = roster();
    const added = call('player', { name: 'Leo' }).view.players.find(
      (p: { name: string }) => p.name === 'Leo',
    );
    const { id } = call('create', { gameId, members: [...members, added.id] }).view.match;
    const [p0, p1, p2] = original;
    const saved = call('score', { id, action, values: { p0, p1, p2 } });
    expect(saved.view.match.actions[0].id).toBe(next);
    const reopened = nativeClient('fr');
    reopened('init', { state: saved.state });
    const undone = reopened('undo', { id });
    const form = undone.view.match.actions[0];
    expect(form.id).toBe(action);
    expect(form.fields.map((f: { value: string }) => f.value)).toEqual(original);
    expect(undone.view.match.canUndo).toBe(false);
    const restored = nativeClient('fr');
    restored('init', { state: undone.state });
    const corrected = restored('score', { id, action, values: { p0: '0' } }).view.match;
    expect(corrected.actions[0].id).toBe(next);
    if (gameId === '6-qui-prend') {
      expect(corrected.players.map((p: { score: string }) => p.score)).toEqual(['0', p1, p2]);
      restored('score', { id, action: next });
      expect(restored('undo', { id }).view.match.actions[0].id).toBe(next);
    } else {
      restored('score', { id, action: next, values: { won: '1' } });
      expect(restored('undo', { id }).view.match.actions[0].id).toBe(next);
    }
    expect(
      restored('undo', { id }).view.match.actions[0].fields.map((f: { value: string }) => f.value),
    ).toEqual(['0', p1, p2]);
  },
);
