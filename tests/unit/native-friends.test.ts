import { expect, it } from 'vitest';
import { addPlayers, nativeClient, openSession } from '../fixtures/native';
import { find, openLibrary, tables } from '../../src/native/library';
import { detail } from '../../src/native/matches';
import { personal } from '../../src/native/personal';
import { championshipDays } from '#lib/storage/pairings';

function event(format: string, count = 3) {
  const call = openSession();
  const members = addPlayers(call, count);
  const day = 20600;
  const gameId = 'qwixx';
  const base = { name: 'Weekend', format, members, firstDay: day, gameId };
  const id = call('competition', base).savedId;
  const view = () => call('view').view.competitions[0];
  const play = (game = gameId, ok = true) =>
    call('create', { competitionId: id, gameId: game, expected: view().played.length }, ok).view
      ?.match;
  const score = (id: string, a = '3', b = '2') =>
    call('score', { action: 'score', id, values: { p0_blue: a, p1_blue: b } }).view.match;
  const snapshot = () => call('snapshot').export;
  return { call, members, id, view, play, score, snapshot, base };
}

it('rejects a stale ballot when the event list is empty', () => {
  const call = openSession();
  const before = call('snapshot').export;
  call('voteNight', { id: 'missing', count: 0, expected: 0, gameId: 'qwixx' }, false);
  expect(call('snapshot').export).toBe(before);
});

it('keeps ballots private until every active side has voted and restricts a tie to the leaders', () => {
  const { call, members, id, view, play, score, snapshot } = event('night', 4);
  const vote = (count: number, gameId: string, ok = true) =>
    call('voteNight', { id, owner: members[count], gameId, count, expected: 0 }, ok);
  vote(0, 'belote', false);
  vote(1, 'qwixx', false);
  vote(0, 'qwixx');
  vote(0, 'qwixx', false);
  expect(view().next.vote).toEqual({ count: 1, results: [] });
  play('qwixx', false);
  vote(1, 'yams');
  expect(nativeClient()('init', { state: snapshot() }).view.competitions[0]).toEqual(view());
  vote(2, 'qwixx');
  vote(3, 'yams');
  expect(view().next.vote.results).toEqual([
    { id: 'qwixx', count: 2 },
    { id: 'yams', count: 2 },
  ]);
  play('clever', false);
  const first = play();
  vote(0, 'qwixx', false);
  score(first.id);
  expect(view().next.vote).toBeUndefined();
  vote(0, 'qwixx', false);
});

it('clears ballots on request, incompatible team edits or a change to the active lineup', () => {
  const { call, id, members, snapshot, view } = event('night', 4);
  const vote = { id, owner: members[0], count: 0, expected: 0, gameId: 'qwixx' };
  call('voteNight', vote);
  const bad = JSON.parse(snapshot());
  bad.competitions[0].votes = ['times-up'];
  call('replace', { data: JSON.stringify(bad) }, false);
  call('voteNight', { id, count: 1, expected: 0, gameId: '' });
  expect(view().next.vote).toBeUndefined();
  call('voteNight', vote);
  call('changeNight', { id, expected: 0, members: members.slice(0, 2) });
  expect(view().next.vote).toBeUndefined();
  const teams = [0, 2].map(
    (n) => call('team', { name: 'T' + n, members: members.slice(n, n + 2) }).savedId,
  );
  const night = call('competition', {
    name: 'Club',
    teams: true,
    members: teams,
    format: 'night',
  }).savedId;
  call('voteNight', { id: night, owner: teams[0], count: 0, expected: 0, gameId: 'belote' });
  call('team', { id: teams[0], name: 'T0', members: [members[0]] });
  expect(view().next.vote).toBeUndefined();
});

it('balances every seed over a cycle and reverses every opening in the return cycle', () => {
  for (let size = 2; size <= 16; size++) {
    const ids = Array.from({ length: size }, (_, i) => String(i));
    const cycle = (index: number) =>
      [...championshipDays(ids, index, 1, true)].flatMap((day) => day.pairs);
    const pairs = cycle(0);
    expect(new Set(pairs.map((pair) => [...pair].sort().join())).size).toBe(
      (size * (size - 1)) / 2,
    );
    const starts = ids.map((id) => pairs.filter(([first]) => first === id).length);
    expect(Math.max(...starts) - Math.min(...starts)).toBeLessThanOrEqual(1);
    expect(cycle(1)).toEqual(pairs.map(([a, b]) => [b, a]));
  }
});

it.each(['league', 'championship'])(
  'keeps existing %s schedules on the old opening order',
  (format) => {
    const { call, id, snapshot, view, play, score } = event(format, 5);
    expect(view().next.names).toEqual(['P1', 'P4']);
    const archive = JSON.parse(snapshot());
    const saved = archive.competitions[0];
    expect(saved.balancedOpeners).toBe(true);
    saved.balancedOpeners = false;
    call('replace', { data: JSON.stringify(archive) }, false);
    delete saved.balancedOpeners;
    call('replace', { data: JSON.stringify(archive) });
    expect(view().next.names).toEqual(['P4', 'P1']);
    score(play().id);
    const restored = nativeClient();
    const entry = restored('init', { state: snapshot() }).view.competitions[0];
    expect(entry.next.names).toEqual(['P2', 'P3']);
    if (format === 'championship') {
      expect(entry.schedule[0].fixtures.map((item: { names: string[] }) => item.names)).toEqual([
        ['P4', 'P1'],
        ['P2', 'P3'],
      ]);
    }
    const match = restored('create', { competitionId: id, gameId: 'qwixx', expected: 1 }).view
      .match;
    expect(match.participants).toBe('P2 · P3');
  },
);

it('runs a recurring championship with match days, rotating byes and cumulative standings', () => {
  const { call, id, base, snapshot, play, score, view } = event('championship');
  call('competition', { ...base, firstDay: 0.1 }, false);
  call('finishChampionship', { id }, false);
  const first = view().schedule;
  expect(first.map((day: { day: number }) => day.day)).toEqual([20600, 20607, 20614]);
  expect(new Set(first.map((day: { bye: string }) => day.bye)).size).toBe(3);
  for (const day of first) {
    expect(view().next).toMatchObject({
      round: day.round,
      names: day.fixtures[0].names,
      bye: day.bye,
    });
    const m = play();
    call('finishChampionship', { id }, false);
    score(m.id);
  }
  expect(view().schedule[0].day).toBe(20621);
  expect(view().next.names).toEqual(first[0].fixtures[0].names.slice().reverse());
  expect(view().table.map((row: { played: number }) => row.played)).toEqual([2, 2, 2]);
  expect(nativeClient()('init', { state: snapshot() }).view.competitions[0]).toEqual(view());
  const m = play();
  call('cancel', { id: m.id });
  expect(view().next.round).toBe(4);
  score(play().id, '2', '2');
  call('finishChampionship', { id });
  expect(view().finished).toBe(true);
  expect(view().next).toBeUndefined();
  expect(nativeClient()('init', { state: snapshot() }).view.competitions[0]).toEqual(view());
  play('qwixx', false);
});

it('closes a championship mid-day and protects its only completed result', () => {
  const { call, id, snapshot, play, score, view } = event('championship', 4);
  const first = play();
  score(first.id);
  call('finishChampionship', { id });
  expect(view()).toMatchObject({ finished: true, played: [{ id: first.id }] });
  expect(view().next).toBeUndefined();
  const before = snapshot();
  expect(call('deleteMatch', { id: first.id }, false).error).toContain('finished championship');
  expect(snapshot()).toBe(before);
  expect(nativeClient()('init', { state: before }).view.competitions[0]).toEqual(view());
});

it('keeps every pairing on the same match day and resumes a scheduled match', () => {
  const { call, snapshot, view, play, score } = event('championship', 4);
  expect(view().schedule[0].fixtures).toHaveLength(2);
  const first = play();
  call('pause', { id: first.id });
  expect(nativeClient()('init', { state: snapshot() }).view.competitions[0]).toEqual(view());
  call('resume', { id: first.id });
  score(first.id);
  expect(view().schedule[0].fixtures[1].active).toBe(true);
  expect(view().next.round).toBe(1);
  score(play().id);
  expect(view().next.round).toBe(2);
});

it('preserves a vote while previewing a correction but clears it when the match actually reopens', () => {
  const { call, id, members, view, snapshot } = event('night', 2);
  const game = call('create', {
    competitionId: id,
    gameId: 'darts',
    expected: 0,
    values: { start: '101', entry: 'visit' },
  }).view.match;
  const win = call('score', { id: game.id, action: 'visit', values: { total: '101' } }).view.match;
  call('voteNight', { id, owner: members[0], expected: 1, count: 0, gameId: 'qwixx' });
  const before = snapshot();
  call('preview', {
    id: game.id,
    action: 'correct',
    values: { revision: win.revision, sequence: '2', total: '40' },
  });
  expect(snapshot()).toBe(before);
  call('correct', { id: game.id, revision: win.revision, sequence: 2, values: { total: '40' } });
  expect(view().pending).toBe(game.id);
  call('cancel', { id: game.id });
  expect(view().next.vote).toBeUndefined();
  expect(nativeClient()('init', { state: snapshot() }).view.competitions[0]).toEqual(view());
});

it('keeps team standings separate when a different series is extended and restored', () => {
  const { call, members, play, score, snapshot } = event('night', 4);
  const first = score(play().id);
  const second = score(call('rematch', { id: first.id }).view.match.id);
  const teams = [0, 2].map(
    (n) => call('team', { name: 'T' + n, members: members.slice(n, n + 2) }).savedId,
  );
  const { id } = call('create', {
    gameId: 'petanque',
    teams: true,
    members: teams,
    values: { target: '11' },
  }).view.match;
  for (let i = 0; i < 4; i++)
    call('score', { id, action: 'points', values: { side: teams[0], points: '3' } });
  const other = call('rematch', { id }).view.match;
  call('rematch', { id: second.id });
  const restored = nativeClient();
  restored('init', { state: snapshot() });
  expect(restored('match', { id: other.id }).view.match.series).toMatchObject({
    played: 1,
    standings: [
      { name: 'T0', wins: 1 },
      { name: 'T2', wins: 0 },
    ],
  });
  expect(restored('match', { id: first.id }).view.match.series.played).toBe(2);
});

it('counts a restored draw with no winner list in both the series and personal results', () => {
  const { call, play, score, snapshot } = event('night', 2);
  const tied = score(play().id, '2', '2');
  const next = call('rematch', { id: tied.id }).view.match;
  const lib = openLibrary(snapshot());
  const { matches } = tables(lib);
  const draw = find(matches, tied.id);
  const projection = { ...lib.restored.get(draw)! };
  delete projection.winnerIds;
  lib.restored.set(draw, projection);
  expect(detail(lib, find(matches, next.id), 'en').series).toMatchObject({ played: 1, draws: 1 });
  expect(personal(lib, draw.playersSnapshot[0]!.id).dashboard?.overall).toMatchObject({
    played: 1,
    wins: 0,
    streak: 0,
  });
});

it('tracks only explicit rematches, handles draws and drops cancelled or deleted games', () => {
  const { call, play, score, snapshot } = event('night', 2);
  const first = score(play().id);
  const again = (id: string) => call('rematch', { id }).view.match;
  const list = () => call('view').view.matches;
  expect(first.highlights).toMatchObject({ entries: 1 });
  expect(first.highlights.seconds).toBeGreaterThanOrEqual(0);
  expect(list()[0].winnerNames).toEqual(['P0']);
  expect(list()[0].seriesId).toBeUndefined();
  const second = again(first.id);
  expect(list().map((row: { seriesId: string }) => row.seriesId)).toEqual([first.id, first.id]);
  expect(second.highlights).toBeUndefined();
  expect(second.series).toMatchObject({
    played: 1,
    draws: 0,
    standings: [
      { name: 'P0', wins: 1 },
      { name: 'P1', wins: 0 },
    ],
  });
  const tied = score(second.id, '3', '3');
  expect(tied.series).toMatchObject({ played: 2, draws: 1 });
  expect(list().find((row: { id: string }) => row.id === second.id).winnerNames).toEqual(
    tied.players.filter((p: { winner: boolean }) => p.winner).map((p: { name: string }) => p.name),
  );
  const last = score(again(second.id).id);
  expect(last.series.played).toBe(3);
  const restored = nativeClient();
  restored('init', { state: snapshot() });
  expect(restored('match', { id: first.id }).view.match.series.played).toBe(3);
  const quick = call('create', { repeatId: first.id }).view.match;
  expect(quick.series).toBeUndefined();
  call('cancel', { id: quick.id });
  call('cancel', { id: again(first.id).id });
  const bad = JSON.parse(snapshot());
  bad.rematchSeries[0].push(first.id);
  call('replace', { data: JSON.stringify(bad) }, false);
  const other = call('create', {
    gameId: 'yams',
    members: first.players.map((p: { id: string }) => p.id),
  }).view.match;
  const mixed = JSON.parse(snapshot());
  mixed.rematchSeries[0].push(other.id);
  call('replace', { data: JSON.stringify(mixed) }, false);
  call('deleteMatch', { id: second.id });
  expect(call('match', { id: last.id }).view.match.series).toMatchObject({ played: 2, draws: 0 });
  call('deleteMatch', { id: last.id });
  expect(call('match', { id: first.id }).view.match.series).toBeUndefined();
  expect(JSON.parse(snapshot()).rematchSeries).toBeUndefined();
  expect(list().every((row: { seriesId?: string }) => !row.seriesId)).toBe(true);
});

it('accepts championship start dates through 2199 and rejects dates outside the same range on restore', () => {
  const { call, base, snapshot } = event('championship', 2);
  const firstDay = Date.UTC(2200, 0, 1) / 86_400_000;
  call('competition', { ...base, firstDay: firstDay - 1 });
  const before = snapshot();
  const invalid = JSON.parse(before);
  invalid.competitions[0].firstDay = firstDay;
  call('competition', { ...base, firstDay }, false);
  call('replace', { data: JSON.stringify(invalid) }, false);
  expect(snapshot()).toBe(before);
});

it('does not reassign the return fixture of a two-player championship to an earlier match day', () => {
  const { call, play, score, view, snapshot } = event('championship', 2);
  const first = play();
  score(first.id);
  const second = play();
  expect(view().played[1]).toMatchObject({ id: second.id, round: 2 });
  const before = snapshot();
  call('deleteMatch', { id: first.id }, false);
  expect(snapshot()).toBe(before);
  call('deleteMatch', { id: second.id });
  expect(view().next.round).toBe(2);
});

it('accepts ballots only from the revised lineup and never during a paused game', () => {
  const { call, id, members, snapshot, play, view } = event('night', 3);
  const active = [members[2], members[0]];
  call('changeNight', { id, expected: 0, members: active });
  const vote = { id, owner: active[0], count: 0, expected: 0, gameId: 'qwixx' };
  call('voteNight', { ...vote, owner: members[0] }, false);
  call('voteNight', vote);
  const withBallot = snapshot();
  expect(call('changeNight', { id, expected: 0, members: active }).state).toBeUndefined();
  expect(snapshot()).toBe(withBallot);
  expect(view().next.vote).toEqual({ count: 1, results: [] });
  call('voteNight', { ...vote, count: 1, owner: active[1] });
  call('voteNight', { ...vote, count: 2, owner: members[1] }, false);
  expect(view().next.vote.results).toEqual([{ id: 'qwixx', count: 2 }]);
  const m = play();
  call('pause', { id: m.id });
  const before = snapshot();
  call('voteNight', { ...vote, expected: 1 }, false);
  call('finishNight', { id }, false);
  call('changeNight', { id, expected: 1, members }, false);
  expect(snapshot()).toBe(before);
});
