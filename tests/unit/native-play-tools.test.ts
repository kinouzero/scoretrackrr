import { afterEach, expect, it, vi } from 'vitest';
import { insights } from '../../src/native/insights';
import { openLibrary, tables } from '../../src/native/library';
import { append } from '../../src/native/matches';
import { nativeClient, openSession, addPlayers } from '../fixtures/native';

function roster(count = 2) {
  const call = openSession();
  const members: string[] = addPlayers(call, count);
  const game = (gameId: string, values = {}) =>
    call('create', { gameId, values, members }).view.match;
  const insight = (action: string, data: Record<string, unknown>, ok = true) =>
    call('insights', { action, ...data }, ok);
  return { call, game, members, insight };
}

afterEach(() => {
  vi.useRealTimers();
});

it('picks playable titles and forms balanced, disjoint reusable teams', () => {
  const { call, members, insight } = roster(6);
  const former = call('team', { name: 'Former', members: members.slice(0, 3) }).savedId;
  const rivals = call('team', { name: 'Rivals', members: members.slice(3) }).savedId;
  const pair = { teams: true, members: [former, rivals] };
  const match = call('create', { gameId: 'petanque', ...pair }).view.match;
  for (const n of [3, 3, 3, 3, 1])
    call('score', { id: match.id, action: 'points', values: { side: former, points: String(n) } });
  expect(insight('season', { gameId: 'petanque', teams: true }).season.rows[0]).toMatchObject({
    name: 'Former',
    rank: 1,
    rating: 1516,
    recentChanges: [16],
  });
  expect(insight('season', { gameId: 'petanque' }).season.count).toBe(0);
  const before = call('snapshot').export;
  const ids = (rows: { id: string }[]) => rows.map((g) => g.id);
  const teamGames = ids(insight('suggest', { ...pair, minutes: 60 }).suggestions);
  expect(ids(insight('suggest', pair).suggestions)).toEqual(teamGames);
  expect(teamGames).toContain('times-up');
  expect(teamGames).not.toContain('belote');
  const games = ids(insight('suggest', { members, minutes: 20 }).suggestions);
  expect(games).toContain('darts');
  expect(games).toContain('flip-7');
  expect(
    ids(insight('suggest', { members: members.slice(0, 2), minutes: 20 }).suggestions),
  ).not.toContain('flip-7');
  expect(games).not.toContain('qwixx');
  expect(games).not.toContain('times-up');
  expect(insight('suggest', { members, minutes: 1 }).suggestions).toEqual([]);
  const groups: string[][] = insight('balance', { members, count: 2 }).groups;
  expect(groups.flat().sort()).toEqual([...members].sort());
  expect(groups.map((g) => g.length)).toEqual([3, 3]);
  for (const g of groups)
    expect(g.filter((p) => members.slice(0, 3).includes(p)).length).toBeGreaterThan(0);
  expect(
    insight('balance', { members: members.slice(0, 5) })
      .groups.map((g: string[]) => g.length)
      .sort(),
  ).toEqual([2, 3]);
  insight('balance', { members, count: 4 }, false);
  insight('balance', { members: [...members, members[0]] }, false);
  insight('suggest', { members, minutes: -1 }, false);
  insight('suggest', { members: [former, former], teams: true }, false);
  insight('season', { gameId: 'petanque', from: 10, to: 1 }, false);
  insight('unknown', {}, false);
  for (const action of ['balance', 'suggest', 'chart', 'recap']) insight(action, {}, false);
  expect(call('snapshot').export).toEqual(before);
  const created = call('createTeams', {
    groups: groups.map((members, i) => ({ name: 'Side ' + i, members })),
  });
  expect(created.view.teams).toHaveLength(4);
});

it('preserves actual lineups and historical scores across changes, restarts and closing', () => {
  const { call, members, insight } = roster(4);
  const original = members.slice(0, 3);
  const { savedId: id } = call('competition', {
    format: 'night',
    name: 'Friday',
    members: original,
  });
  const shuffle = (members: string[], expected: number, ok = true) =>
    call('changeNight', { id, members, expected }, ok);
  const play = (expected: number) =>
    call('create', { gameId: 'qwixx', competitionId: id, expected }).view.match;
  const first = play(0);
  expect(insight('recap', { id }).recap).toEqual({
    count: 0,
    top: [],
    player: '',
    comeback: 0,
    seconds: 0,
  });
  shuffle(members, 1, false);
  call('score', { id: first.id, action: 'score', values: { p0_blue: '4', p1_blue: '2' } });
  shuffle(members, 0, false);
  shuffle([members[2]!, members[2]!], 1, false);
  const next = [members[1]!, members[3]!, members[0]!];
  expect(shuffle(next, 1).view.competitions[0].next.ids).toEqual(next);
  const second = play(1);
  expect(second.players.map((p: { id: string }) => p.id)).toEqual(next);
  const scored = call('score', {
    id: second.id,
    action: 'score',
    values: { p0_blue: '4', p1_blue: '2' },
  });
  const table = scored.view.competitions[0].table;
  expect(table.find((r: { id: string }) => r.id === members[2])).toMatchObject({
    played: 1,
    points: 0,
  });
  expect(table.find((r: { id: string }) => r.id === members[1])).toMatchObject({
    played: 2,
    points: 3,
  });
  const recap = insight('recap', { id }).recap;
  expect(recap).toMatchObject({
    count: 2,
    top: expect.arrayContaining(['P0', 'P1']),
    player: 'P1',
    comeback: 1,
  });
  shuffle(original, 2);
  const portable = call('snapshot').export;
  const other = nativeClient();
  expect(other('init', { state: portable }).view.competitions[0]).toMatchObject({
    table,
    next: { ids: original },
  });
  const forged = JSON.parse(portable);
  forged.competitions[0].active = ['bad', 'bad'];
  other('replace', { data: JSON.stringify(forged) }, false);
  expect(other('snapshot').export).toBe(portable);
  call('finishNight', { id });
  shuffle(next, 2, false);
  expect(insight('recap', { id }).recap).toEqual(recap);
});

it('uses local calendar boundaries, actual play time and Elo, ignoring pauses and incomplete matches', () => {
  const epoch = Date.UTC(2026, 1, 1);
  vi.useFakeTimers({ now: epoch });
  const { call, members, game, insight } = roster();
  const match = game('qwixx');
  vi.advanceTimersByTime(60000);
  call('pause', { id: match.id });
  vi.advanceTimersByTime(900000);
  expect(insight('chart', { id: match.id }).chart).toMatchObject({
    seconds: 60,
    remaining: 840,
    samples: 0,
  });
  call('resume', { id: match.id });
  vi.advanceTimersByTime(120000);
  call('score', { action: 'score', id: match.id, values: { p1_blue: '3' } });
  const season = (extra = {}) => insight('season', { gameId: 'qwixx', ...extra }).season;
  expect(season({ from: epoch, to: epoch + 1 })).toMatchObject({
    seconds: 180,
    count: 1,
    average: 180,
    rows: [
      { rating: 1516, recentChanges: [16], name: 'P1', wins: 1, run: 1, badges: ['first'] },
      { rating: 1484, recentChanges: [-16], name: 'P0', wins: 0 },
    ],
  });
  expect(season({ to: epoch }).count).toBe(0);
  const ended = insight('chart', { id: match.id }).chart;
  expect(ended.seconds).toBe(180);
  expect(ended.remaining).toBeUndefined();
  expect(insight('suggest', { members, minutes: 4 }).suggestions).toMatchObject([
    { id: 'qwixx', minutes: 3, samples: 1 },
  ]);
  for (let i = 1; i < 10; i++) {
    vi.advanceTimersByTime(90000);
    call('score', { action: 'score', id: game('qwixx').id, values: { p1_blue: '3' } });
  }
  expect(season().rows[0]).toMatchObject({ run: 10, badges: ['first', 'streak'] });
  call('score', { action: 'score', id: game('qwixx').id, values: { p1_blue: '2', p0_blue: '2' } });
  game('qwixx');
  expect(season()).toMatchObject({
    count: 11,
    rows: [
      { run: 0, wins: 10, rating: 1601, recentChanges: [9, 9, 8, 7, -9] },
      { run: 0, wins: 0, rating: 1399, recentChanges: [-9, -9, -8, -7, 9] },
    ],
  });
});

it('shares Elo places on a tie and averages results against both opponents', () => {
  const { call, game, insight } = roster(3);
  const { id } = game('qwixx');
  const standings = () => insight('season', { gameId: 'qwixx' }).season.rows;
  call('score', { id, action: 'score', values: { p0_blue: '3', p1_blue: '3', p2_blue: '1' } });
  expect(standings()).toMatchObject([
    { name: 'P0', rank: 1, rating: 1508, recentChanges: [8] },
    { name: 'P1', rank: 1, rating: 1508, recentChanges: [8] },
    { name: 'P2', rank: 3, rating: 1484, recentChanges: [-16] },
  ]);
});

it('counts draws for experience but keeps ratings level and sorts tied players by name', () => {
  const { call, members, insight } = roster(4);
  const pair = members.slice(0, 2).reverse();
  for (let played = 1; played <= 25; played++) {
    const { id } = call('create', { gameId: 'qwixx', members: pair }).view.match;
    call('score', { id, action: 'score', values: { p1_blue: '2', p0_blue: '2' } });
    if (played === 24)
      expect(insight('season', { gameId: 'qwixx' }).season.rows[0].badges).toEqual([]);
  }
  const { season } = insight('season', { gameId: 'qwixx' });
  expect(season.rows).toMatchObject(
    ['P0', 'P1'].map((name) => ({
      name,
      played: 25,
      rank: 1,
      recentChanges: [0, 0, 0, 0, 0],
      wins: 0,
      badges: ['veteran'],
      rating: 1500,
    })),
  );
  expect(insight('balance', { members }).groups).toEqual([
    [members[0], members[3]],
    [members[1], members[2]],
  ]);
});

it('samples long charts, keeps the final visit and distinguishes matching display names', () => {
  const { call, members } = roster();
  const lib = openLibrary(
    call('create', { gameId: 'darts', members, values: { entry: 'visit', start: '301' } }).state,
  );
  const source = tables(lib).matches[0]!;
  const match = {
    ...source,
    playersSnapshot: source.playersSnapshot.map((p) => ({ ...p, displayName: 'Alex' })),
  };
  append(
    lib,
    match,
    Array.from({ length: 241 }, (_, i) => ({
      type: 'record' as const,
      ownerId: members[i % 2]!,
      values: { total: i === 240 ? 60 : 0, checkout: 0 },
    })),
  );
  const chart = insights(lib, { action: 'chart', id: match.id }).chart!;
  expect(chart.turns).toEqual([...Array.from({ length: 121 }, (_, i) => 2 * i), 241]);
  expect(chart.lines.map((line) => line.name)).toEqual(['Alex · 1', 'Alex · 2']);
  expect(chart.lines.map((line) => line.values.slice(-2))).toEqual([
    [301, 241],
    [301, 301],
  ]);
});

it('plots the active leg in a multi-leg no-score Cricket match', () => {
  const { call, game, insight } = roster();
  const { id } = game('cricket', { legs: '2', cricketPoints: 'false' });
  call('board', { id, frame: '3.4@' });
  expect(insight('chart', { id }).chart).toMatchObject({
    marks: true,
    turns: [0, 1],
    lines: [{ values: [0, 3] }, { values: [0, 0] }],
  });
});

it('rotates the dealer on a new hand only, including after a reload', () => {
  const { call, game } = roster();
  const { id, dealer, actions } = game('skull-king');
  expect(dealer).toBe('P0');
  expect(actions[0].fields.map((f: { label: string }) => f.label)).toEqual(['P0', 'P1']);
  call('score', { id, action: 'bids', values: { p0: '0', p1: '0' } });
  call('score', { id, action: 'result', values: { won: '0' } });
  const end = call('score', { id, action: 'result', values: { won: '0' } });
  expect(end.view.match.dealer).toBe('P0');
  const next = call('score', { id, action: 'nextRound' });
  const other = nativeClient();
  other('init', { state: next.state });
  expect(other('match', { id }).view.match.dealer).toBe('P1');
  expect(other('undo', { id }).view.match.dealer).toBe('P0');
});

it('checks remote ownership and revision, and redraws only effective turns after undo', () => {
  const { call, game, members, insight } = roster();
  const first = game('petanque');
  const { id, entryRevision } = first;
  const command = { id, action: 'score', points: 2, owner: members[0], entryRevision };
  expect(first.remote).toMatchObject({ score: true, owner: 'required' });
  call('remote', { ...command, owner: 'bad' }, false);
  call('remote', { ...command, owner: undefined }, false);
  call('remote', { ...command, points: -1 }, false);
  call('remote', { ...command, entryRevision: undefined }, false);
  const second = call('remote', command).view.match;
  call('remote', command, false);
  const third = call('remote', {
    ...command,
    points: 3,
    owner: members[1],
    entryRevision: second.entryRevision,
  }).view.match;
  const chart = () => insight('chart', { id }).chart;
  expect(chart()).toMatchObject({
    turns: [0, 1, 2],
    lines: [{ values: [0, 2, 2] }, { values: [0, 0, 3] }],
    changeCount: 1,
    changes: [{ turn: 2, name: 'P1' }],
  });
  const undone = call('remote', { id, action: 'undo', entryRevision: third.entryRevision }).view
    .match;
  expect(chart()).toMatchObject({ turns: [0, 1], changeCount: 0 });
  call('pause', { id });
  call('remote', { ...command, entryRevision: undone.entryRevision }, false);
});

it('keeps remote dart entry subject to the live game rules and handoff', () => {
  const { call, game, members } = roster();
  const { id, entryRevision } = game('darts', { start: '301' });
  const input = { id, entryRevision, action: 'score', points: 60 };
  call('remote', { ...input, owner: members[1] }, false);
  call('remote', { ...input, points: 36 }, false);
  const hit = call('remote', input).view.match;
  expect(hit.dartsThrown).toEqual(['T20']);
  const next = call('remote', { id, entryRevision: hit.entryRevision, action: 'next' }).view.match;
  expect(next.players[1].active).toBe(true);
  const visit = game('darts', { start: '301', entry: 'visit' });
  const scored = call('remote', {
    id: visit.id,
    action: 'score',
    entryRevision: visit.entryRevision,
    points: 100,
  }).view.match;
  expect(scored.players[0].score).toBe('201');
});

it('interleaves teammates when dealing and names the current teammate for assisted play', () => {
  const { call, members, insight } = roster(4);
  const a = call('team', { name: 'Blue', members: members.slice(0, 2) }).savedId;
  const b = call('team', { name: 'Yellow', members: members.slice(2) }).savedId;
  const pair = { members: [a, b], teams: true };
  const first = call('create', { gameId: 'belote', ...pair }).view.match;
  expect(first.dealer).toBe('P0');
  for (const name of ['P2', 'P1', 'P3', 'P0']) {
    expect(
      call('score', { action: 'score', id: first.id, values: { p0: '60', p1: '102' } }).view.match
        .dealer,
    ).toBe(name);
  }
  expect(insight('suggest', { ...pair, minutes: 60 }).suggestions).toContainEqual(
    expect.objectContaining({ id: 'belote' }),
  );
  const game = call('create', { gameId: 'molkky', ...pair }).view.match;
  expect(game.players[0].member).toBe('P0');
  const next = call('remote', {
    id: game.id,
    action: 'score',
    entryRevision: game.entryRevision,
    owner: a,
    points: 7,
  }).view.match;
  expect(next.players[0].score).toBe('7');
  expect(next.players[1].member).toBe('P2');
  const timer = call('create', { gameId: 'times-up', ...pair }).view.match;
  const running = call('score', { id: timer.id, action: 'startTimer' }).view;
  expect(running.match.deadline).toBeGreaterThan(0);
  expect(running.matches.find((m: { id: string }) => m.id === timer.id).liveDeadline).toEqual(
    running.match.deadline,
  );
});

it.each([true, false])(
  'awards Yams achievements only for successful rolls (scratch: %s)',
  (scratch) => {
    const { call, game, insight } = roster(1);
    const { id } = game('yams');
    const points = [1, 2, 3, 4, 5, 6, 18, 24, 25, 30, 40, 50, 21];
    for (const [category, value] of points.entries()) {
      call('score', {
        id,
        action: 'score',
        values: {
          category: String(category),
          points: String(scratch && category === 11 ? 0 : value),
        },
      });
    }
    const { season } = insight('season', { gameId: 'yams' });
    expect(season.rows[0]).toMatchObject({
      rating: 1500,
      badges: scratch
        ? expect.not.arrayContaining(['yams'])
        : expect.arrayContaining(['complete', 'yams']),
    });
    if (scratch) expect(season.rows[0].badges).not.toContain('complete');
    expect(insight('chart', { id }).chart.turns).toHaveLength(14);
  },
);

it('counts 180 once for the X01 winner and removes awards when deleting the match', () => {
  const { call, game, insight } = roster();
  const { id } = game('darts', { entry: 'visit', start: '301' });
  for (const total of [180, 100, 121])
    call('score', { id, action: 'visit', values: { total: String(total) } });
  expect(insight('season', { gameId: 'darts' }).season.rows[0].badges).toContain('maximum');
  call('deleteMatch', { id });
  expect(insight('season', { gameId: 'darts' }).season.count).toBe(0);
});

it('awards a no-score Cricket closure to its winner and plots marks rather than zeroes', () => {
  const { call, members, insight } = roster();
  const event = call('competition', { format: 'night', name: 'Cricket night', members }).savedId;
  const { id } = call('create', {
    competitionId: event,
    expected: 0,
    gameId: 'cricket',
    values: { cricketPoints: 'false' },
  }).view.match;
  for (const frame of [
    '3.4@3.4@6.0@',
    'OUT@OUT@OUT@',
    '1.4@10.0@11.3@',
    'OUT@OUT@OUT@',
    '3.1@8.0@4.0@',
  ]) {
    const { view } = call('board', { id, frame });
    if (view.match.status !== 'finished') call('score', { id, action: 'handoff' });
  }
  expect(call('view').view.competitions[0].table).toMatchObject([
    { points: 1, wins: 1 },
    { points: 0, wins: 0 },
  ]);
  expect(insight('season', { gameId: 'cricket' }).season.rows).toMatchObject([
    { rating: 1516 },
    { rating: 1484 },
  ]);
  const { chart } = insight('chart', { id });
  expect(chart.marks).toBe(true);
  expect(chart.lines[0].values.at(-1)).toBe(21);
  expect(chart.lines[1].values.at(-1)).toBe(0);
  expect(chart.changes).toEqual([]);
});

it('excludes time between a victory and a later correction that reopened the match', () => {
  vi.useFakeTimers({ now: Date.UTC(2026, 1, 1) });
  const { call, game, insight } = roster();
  const { id } = game('darts', { entry: 'visit', start: '101' });
  vi.advanceTimersByTime(180000);
  const win = call('score', { id, action: 'visit', values: { total: '101' } }).view.match;
  vi.advanceTimersByTime(86400000);
  expect(insight('season', { gameId: 'darts' }).season.rows[0]).toMatchObject({
    name: 'P0',
    rank: 1,
    recentChanges: [16],
  });
  call('correct', { id, revision: win.revision, sequence: 2, values: { total: '50' } });
  expect(insight('season', { gameId: 'darts' }).season.rows).toEqual([]);
  vi.advanceTimersByTime(60000);
  expect(insight('chart', { id }).chart.seconds).toEqual(240);
  call('score', { id, action: 'visit', values: { total: '101' } });
  const restored = nativeClient();
  restored('init', { state: call('snapshot').export });
  expect(restored('insights', { action: 'season', gameId: 'darts' }).season).toMatchObject({
    seconds: 240,
    average: 240,
    rows: [
      { name: 'P1', rank: 1, recentChanges: [16] },
      { name: 'P0', rank: 2, recentChanges: [-16] },
    ],
  });
});

it('requires explicit double-out confirmation where a remote value would be ambiguous', () => {
  const { call, game } = roster();
  const args = { start: '101', doubleOut: 'true' };
  const visit = game('darts', { ...args, entry: 'visit' });
  call(
    'remote',
    { id: visit.id, action: 'score', entryRevision: visit.entryRevision, points: 101 },
    false,
  );
  const { id } = game('darts', args);
  for (const [sector, multiplier] of [
    ['20', '3'],
    ['7', '3'],
  ])
    call('score', { id, action: 'dart', values: { sector, multiplier } });
  const before = call('match', { id }).view.match;
  expect(before.players[0].score).toBe('20');
  call('remote', { id, action: 'score', entryRevision: before.entryRevision, points: 20 }, false);
  expect(call('match', { id }).view.match.revision).toBe(before.revision);
  expect(
    call('score', { id, action: 'dart', values: { sector: '10', multiplier: '2' } }).view.match
      .status,
  ).toBe('finished');
});
