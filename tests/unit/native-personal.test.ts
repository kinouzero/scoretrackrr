import { afterEach, expect, it, vi } from 'vitest';
import { addPlayers, nativeClient, openSession } from '../fixtures/native';
import { partnerships, strongest } from '../../src/native/performance';
import type { MatchResult } from '#lib/domain/dashboard';
import { parseBackup } from '#lib/storage/backup';

afterEach(() => vi.useRealTimers());

function family() {
  const call = openSession();
  const [id, owner, rival, other] = addPlayers(call, ['Ada', 'Adele', 'Ben', 'Cam']);
  const merge = { id, owner };
  const report = (matchId?: string) =>
    call('insights', { action: 'personal', id, matchId }).personal;
  const visit = (members: (string | undefined)[], teams = false) => {
    const match = call('create', {
      gameId: 'darts',
      members,
      teams,
      values: { start: '101', entry: 'visit' },
    }).view.match;
    call('score', { id: match.id, action: 'visit', values: { total: '101' } });
    return match.id as string;
  };
  return { call, id, owner, rival, other, merge, report, visit };
}

it('merges roster references and replays individual, doubles and paused histories without losing a score', () => {
  const { call, id, owner, rival, other, merge, visit } = family();
  const first = visit([owner, rival]);
  const blue = call('team', { name: 'Blue', members: [owner, other] }).savedId;
  const red = call('team', { name: 'Red', members: [rival] }).savedId;
  visit([blue, red], true);
  call('friendGroup', { name: 'Friends', members: [id, owner, rival] });
  const paused = call('create', { gameId: 'petanque', members: [owner, other] }).view.match.id;
  call('score', { id: paused, action: 'points', values: { side: owner, points: '2' } });
  call('pause', { id: paused });
  const before = call('snapshot').export;
  expect(call('insights', { action: 'previewMerge', ...merge }).merge).toEqual({
    matches: 3,
    teams: 1,
    conflict: false,
    busy: false,
  });
  expect(call('snapshot').export).toEqual(before);
  const merged = call('mergePlayers', merge);
  const next = nativeClient();
  const { view } = next('init', { state: merged.state });
  expect(view.players.map((p: { id: string }) => p.id)).toEqual([id, rival, other]);
  expect(view.teams[0].members).toEqual([id, other]);
  expect(view.friendGroups[0].members).toEqual([id, rival]);
  expect(view.stats[0]).toMatchObject({ name: 'Ada', id, played: 2, wins: 2 });
  expect(next('match', { id: first }).view.match.players[0].name).toBe('Ada');
  expect(next('resume', { id: paused }).view.match.players[0]).toMatchObject({ id, score: '2' });
  expect(next('undo', { id: paused }).view.match.players[0].score).toBe('0');
  expect(parseBackup(next('snapshot').export).tables.matches).toHaveLength(3);
});

it('blocks co-participants, an occupied player and invalid merges without changing the library', () => {
  const { call, id, owner, rival, merge } = family();
  const match = call('create', { gameId: 'darts', members: [owner, rival] }).view.match;
  const before = call('snapshot').export;
  expect(call('insights', { action: 'previewMerge', ...merge }).merge.busy).toBe(true);
  for (const pair of [merge, { id, owner: id }, { id, owner: 'missing' }, { id: rival, owner }])
    call('mergePlayers', pair, false);
  expect(call('snapshot').export).toEqual(before);
  call('pause', { id: match.id });
  expect(call('insights', { action: 'previewMerge', id: rival, owner }).merge.conflict).toBe(true);
  call('mergePlayers', { id: rival, owner }, false);
});

it.each(['darts', 'belote'])(
  'identifies the blocking %s competition before committing a team merge',
  (gameId) => {
    const { call, id, owner, rival, other, merge } = family();
    // Darts would put one person on both sides. Belote would leave a side with one person.
    const groups =
      gameId === 'darts'
        ? [
            [id, rival],
            [owner, other],
          ]
        : [
            [id, owner],
            [rival, other],
          ];
    const members = groups.map(
      (group, i) => call('team', { name: 'Team ' + i, members: group }).savedId,
    );
    const league = call('competition', {
      format: 'league',
      gameId,
      name: 'Winter league',
      teams: true,
      members,
    }).savedId;
    const before = call('snapshot').export;
    const preview = () => call('insights', { action: 'previewMerge', ...merge }).merge;
    expect(preview()).toMatchObject({
      matches: 0,
      conflict: true,
      busy: false,
      competition: 'Winter league',
    });
    expect(call('snapshot').export).toEqual(before);
    expect(call('mergePlayers', merge, false).error).toContain('share');
    expect(call('snapshot').export).toEqual(before);
    call('deleteCompetition', { id: league });
    expect(preview().conflict).toBe(false);
    call('mergePlayers', merge);
  },
);

it('allows a merge when a finished league used different lineups and verifies the archived result', () => {
  const { call, id, owner, rival, other, merge } = family();
  const members = [rival, other].map(
    (person, i) => call('team', { name: 'Team ' + i, members: [person] }).savedId,
  );
  const gameId = 'darts';
  const competitionId = call('competition', {
    format: 'league',
    gameId,
    name: 'Autumn league',
    teams: true,
    members,
  }).savedId;
  const { view } = call('create', {
    competitionId,
    expected: 0,
    gameId,
    values: { start: '101', entry: 'visit' },
  });
  const league = call('score', { id: view.match.id, action: 'visit', values: { total: '101' } })
    .view.competitions[0];
  expect(league.finished).toBe(true);
  call('team', { id: members[0], name: 'Team 0', members: [id] });
  call('team', { id: members[1], name: 'Team 1', members: [owner] });
  expect(call('insights', { action: 'previewMerge', ...merge }).merge.conflict).toBe(false);
  const merged = call('mergePlayers', merge);
  expect(nativeClient()('init', { state: merged.state }).view.competitions[0]).toEqual(league);
});

it('keeps ballots on preview and clears incompatible ones before reopening a merged roster', () => {
  const { call, id, owner, rival, other, merge } = family();
  const members = [
    [id, owner],
    [rival, other],
  ].map((group, i) => call('team', { name: 'Team ' + i, members: group }).savedId);
  const night = call('competition', {
    format: 'night',
    name: 'Cards',
    teams: true,
    members,
  }).savedId;
  call('voteNight', { id: night, owner: members[0], count: 0, expected: 0, gameId: 'belote' });
  const before = call('snapshot').export;
  expect(call('insights', { action: 'previewMerge', ...merge }).merge.conflict).toBe(false);
  expect(call('snapshot').export).toEqual(before);
  const { state, view } = call('mergePlayers', merge);
  const event = view.competitions[0];
  expect(event.next.vote).toBeUndefined();
  expect(event.next.games).not.toContain('belote');
  expect(nativeClient()('init', { state }).view.competitions[0]).toEqual(event);
});

it('keeps individual settings, including the X01 opener and cork, valid after a profile merge', () => {
  const { call, owner, rival, merge, id } = family();
  const match = call('create', {
    gameId: 'darts',
    members: [rival, owner],
    values: { legs: '2', cork: '2', entry: 'visit', start: '101' },
  }).view.match;
  call('score', { id: match.id, action: 'visit', values: { total: '41' } });
  call('pause', { id: match.id });
  call('mergePlayers', merge);
  const data = parseBackup(call('snapshot').export);
  expect(data.tables.matches[0]?.settingsSnapshot).toMatchObject({
    dartsMatch: { firstStarterId: id },
    dartsCorkWinnerId: id,
  });
});

it('counts local days, team wins and yearly highlights and excludes future, active and canceled games', () => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date(2025, 11, 31, 20));
  const { call, id, owner, rival, visit, report } = family();
  expect(report().dashboard.current.played).toBe(0);
  const first = visit([id, rival]);
  vi.setSystemTime(new Date(2026, 0, 1, 1));
  const second = visit([id, owner]);
  const blue = call('team', { name: 'Blue', members: [id, owner] }).savedId;
  const red = call('team', { name: 'Red', members: [rival] }).savedId;
  visit([blue, red], true);
  vi.setSystemTime(new Date(2026, 0, 30, 0));
  const last = visit([rival, id]);
  const canceled = call('create', { gameId: 'darts', members: [id, rival] }).view.match.id;
  call('cancel', { id: canceled });
  call('create', { gameId: 'darts', members: [id, owner] });
  expect(report().dashboard).toMatchObject({
    current: { played: 3, wins: 2 },
    prior: { played: 1, wins: 1 },
    overall: { played: 4, best: 3, streak: 0 },
    years: [
      { year: 2026, summary: { played: 3, favorite: 'darts' } },
      { year: 2025, summary: { played: 1 } },
    ],
  });
  const rankings = call('view').view;
  for (const stats of [rankings.stats, rankings.byGame.darts.stats]) {
    const { form } = stats.find((row: { id: string }) => row.id === id);
    expect(form).toMatchObject({
      current: 0,
      best: 3,
      rival: { name: 'Ben', count: 1, played: 2 },
      partner: { name: 'Adele', count: 1, played: 1 },
    });
    expect(stats.find((row: { id: string }) => row.id === rival).form.partner).toBeUndefined();
  }
  expect(report(first).debrief.previous.played).toBe(0);
  expect(report(second).debrief).toMatchObject({ newStreak: true, streak: 2 });
  expect(report(last).debrief).toMatchObject({
    win: false,
    streak: 0,
    previous: { played: 2, wins: 2 },
  });
  expect(report(canceled).debrief).toBeUndefined();
  vi.setSystemTime(new Date(2026, 0, 1, 3));
  expect(report().dashboard.overall.played).toBe(3);
});

it('tracks completed challenges across a weekend and breaks the streak after a skipped day', () => {
  vi.useFakeTimers({ toFake: ['Date'] });
  const { id, rival, visit, report } = family();
  const noon = new Date(2026, 2, 27, 12);
  for (let offset = 0; offset < 6; offset++) {
    const date = new Date(noon);
    date.setDate(noon.getDate() + offset);
    vi.setSystemTime(date);
    const goal = report().dashboard.daily;
    if (goal.kind !== 'finish') continue;
    visit([id, rival]);
    expect(report().dashboard.daily).toMatchObject({ progress: 1, days: 1 });
    date.setDate(date.getDate() + 1);
    vi.setSystemTime(date);
    expect(report().dashboard.daily).toMatchObject({ kind: 'win', progress: 0, days: 1 });
    visit([id, rival]);
    expect(report().dashboard.daily.days).toBe(2);
    date.setDate(date.getDate() + 2);
    vi.setSystemTime(date);
    expect(report().dashboard.daily.days).toBe(0);
    return;
  }
  throw new Error('No daily goal');
});

it('compares equivalent individual scores across seat changes and ignores later matches', () => {
  vi.useFakeTimers({ toFake: ['Date'] });
  const { call, id, rival, other, report } = family();
  const play = (day: number, guests: (string | undefined)[], first: string, last: string) => {
    vi.setSystemTime(new Date(2026, 9, day, 9));
    const key = call('create', { gameId: 'azul', members: guests }).view.match.id;
    call('score', { id: key, action: 'score', values: { p0_track: first, p1_track: last } });
    return key;
  };
  const initial = play(1, [id, rival], '31', '35');
  const record = play(2, [other, id], '32', '48');
  const latest = play(3, [id, rival], '14', '55');
  expect(report(initial).debrief.record).toBe(false);
  expect(report(record).debrief).toMatchObject({ average: 31, points: 48, record: true });
  expect(report(latest).debrief).toMatchObject({ average: 40, points: 14, record: false });
  expect(call('insights', { action: 'personal', id: other, matchId: latest }).personal).toEqual({});
});

it('renames a participant in an ongoing game night and league without altering other results', () => {
  const { call, id, owner, rival, other, merge, visit } = family();
  const untouched = visit([rival, other]);
  const league = { format: 'league', name: 'League', gameId: 'qwixx' };
  const shared = call('competition', { ...league, members: [owner, id] }).savedId;
  expect(call('insights', { action: 'previewMerge', ...merge }).merge.conflict).toBe(true);
  call('mergePlayers', merge, false);
  call('deleteCompetition', { id: shared });
  call('competition', { ...league, members: [owner, other] });
  const night = call('competition', {
    format: 'night',
    name: 'Friday',
    members: [owner, rival],
  }).savedId;
  call('changeNight', { id: night, expected: 0, members: [owner, rival, other] });
  call('competition', { ...league, name: 'Other', members: [rival, other] });
  const before = parseBackup(call('snapshot').export);
  call('mergePlayers', merge);
  const after = parseBackup(call('snapshot').export);
  expect(after.competitions?.[0]).toEqual(before.competitions?.[0]);
  expect(after.competitions?.[1]?.active).toEqual([id, rival, other]);
  for (const event of after.competitions!.slice(1)) {
    expect(event.members[0]).toEqual({ id, name: 'Ada' });
  }
  expect(after.tables.matches.find((m) => m.id === untouched)).toEqual(before.tables.matches[0]);
  expect(after.tables.scoreEvents).toEqual(before.tables.scoreEvents);
});

it('only rewrites the handoffs involving the merged player', () => {
  const { call, id, owner, other, rival, merge } = family();
  const pause = (first: string) => {
    const { id } = call('create', { gameId: 'cricket', members: [first, rival] }).view.match;
    call('board', { id, frame: 'OUT@OUT@OUT@' });
    call('pause', { id });
    return id;
  };
  const changed = pause(owner!);
  const untouched = pause(other!);
  const { state } = call('mergePlayers', merge);
  call('init', { state });
  expect(call('resume', { id: changed }).view.match.pendingOwner).toBe(id);
  expect(call('resume', { id: untouched }).view.match.pendingOwner).toBe(other);
});

it('preserves the physical handoff and permission records when merging a paused player', () => {
  const { call, id, owner, rival, merge } = family();
  const match = call('create', { gameId: 'darts', members: [owner, rival] }).view.match.id;
  call('board', { id: match, frame: '3.4@3.6@3.3@' });
  const file = JSON.parse(call('pause', { id: match }).state);
  const data = JSON.parse(file.backup);
  const permission = {
    matchId: match,
    playerId: rival,
    grantedBy: owner,
    role: 'scorer',
    revision: 1,
  };
  data.tables.matchPermissions = [permission];
  file.backup = JSON.stringify(data);
  const next = nativeClient();
  next('init', { state: JSON.stringify(file) });
  const merged = next('mergePlayers', merge);
  expect(JSON.parse(merged.state).pendingChange).toEqual({ id: match, owner: id });
  expect(parseBackup(next('snapshot').export).tables.matchPermissions).toEqual([
    { ...permission, grantedBy: id },
  ]);
  expect(next('resume', { id: match }).view.match.pendingOwner).toBe(id);
  expect(next('board', { id: match, frame: 'BTN@' }).view.match.players[1].active).toBe(true);
});

it('leaves a reserved table and its roster intact if a merge is requested', () => {
  const { call, owner, rival, merge } = family();
  const match = call('create', { gameId: 'darts', members: [owner, rival], tableName: 'Table 1' })
    .view.match;
  call('pause', { id: match.id });
  const before = call('snapshot').export;
  expect(call('insights', { action: 'previewMerge', ...merge }).merge.busy).toBe(true);
  call('mergePlayers', merge, false);
  expect(call('snapshot').export).toEqual(before);
  expect(call('match', { id: match.id }).view.match.players[0].id).toBe(owner);
  call('closeTable', { id: match.id });
  expect(call('insights', { action: 'previewMerge', ...merge }).merge.busy).toBe(false);
});

it('rejects incomplete merge requests and returns no activity for an unspecified player', () => {
  const { call, id, owner, rival, visit } = family();
  visit([id, rival]);
  const before = call('snapshot').export;
  call('insights', { action: 'previewMerge', owner }, false);
  call('insights', { action: 'previewMerge', id }, false);
  call('mergePlayers', { id }, false);
  expect(call('insights', { action: 'personal' }).personal.dashboard.overall.played).toBe(0);
  expect(call('snapshot').export).toBe(before);
});

it('recognizes lower penalty records and the most played game across different score sheets', () => {
  const { call, id, rival, report, visit } = family();
  visit([id, rival]);
  const penalty = (points: string) => {
    const match = call('create', { gameId: '6-qui-prend', members: [id, rival] }).view.match.id;
    call('score', { id: match, action: 'penalties', values: { p0: points, p1: '66' } });
    return report(match).debrief;
  };
  expect(penalty('19').record).toBe(false);
  const firstTable = call('view').view;
  expect(firstTable.stats[0].form.bestPoints).toBeUndefined();
  expect(firstTable.byGame['6-qui-prend'].stats[0].form.bestPoints).toBe(19);
  expect(penalty('5')).toMatchObject({ record: true, average: 19, points: 5 });
  expect(report().dashboard.overall).toMatchObject({
    favorite: '6-qui-prend',
    favoriteCount: 2,
    games: 2,
  });
});

it('counts only participating teammates and breaks equal win counts by their rate', () => {
  const match: MatchResult = {
    gameId: 'petanque',
    gameName: 'Pétanque',
    date: '2026-01-02',
    mode: 'teams',
    teams: [{ id: 'blue', name: 'Blue', outcome: 'wins' }],
    players: ['Ada', 'Ben', 'Cam'].map((name) => ({ id: name, name, outcome: 'wins' })),
  };
  const pairs = partnerships(
    [match],
    new Map([
      [
        match,
        [
          { id: 'orange', playerIds: ['Ada', 'Cam'] },
          { id: 'blue', playerIds: ['Ada', 'Ben', 'absent'] },
        ],
      ],
    ]),
  );
  expect([...pairs.get('Ada')!.keys()]).toEqual(['Ben']);
  expect(pairs.has('Cam')).toBe(false);
  const rows = [
    { name: 'Ada', wins: 1, played: 1 },
    { name: 'Ben', wins: 2, played: 5 },
    { name: 'Cam', wins: 2, played: 3 },
  ];
  expect(strongest(rows, (row) => row.wins)).toEqual({ name: 'Cam', count: 2, played: 3 });
});
