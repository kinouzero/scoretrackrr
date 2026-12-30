import { expect, it } from 'vitest';
import { nativeClient, openSession, addPlayers } from '../fixtures/native';
import { formByParticipant } from '../../src/native/performance';
import type { MatchResult } from '#lib/domain/dashboard';

function start(format: string, count = 4) {
  const call = openSession();
  const members: string[] = addPlayers(call, count);
  const entry = call('competition', {
    format,
    name: 'Friday',
    members,
    gameId: format === 'melee' ? 'petanque' : 'qwixx',
  });
  const event = () => call('view').view.competitions[0];
  const play = (gameId = 'qwixx') =>
    call('create', { competitionId: entry.savedId, gameId, expected: event().played.length }).view
      .match;
  const score = (id: string, values: Record<string, string> = { p0_blue: '4' }) =>
    call('score', { action: 'score', id, values }).view.competitions[0];
  return { call, members, play, score, event, id: entry.savedId };
}
it('keeps game nights, ties, quick starts and local/cloud scores consistent', () => {
  const { event, call, play, score, id } = start('night', 3);
  const first = play();
  expect(event().pending).toBe(first.id);
  call('finishNight', { id }, false);
  call('create', { gameId: 'qwixx', competitionId: id, expected: 1 }, false);
  const firstTable = score(first.id, { p0_blue: '3', p1_blue: '2', p2_blue: '2' }).table;
  expect(firstTable.map((r: { points: number }) => r.points)).toEqual([2, 1, 1]);
  const other = play('clever');
  score(other.id, { p1_green: '10', p2_green: '6' });
  expect(event().table[0].name).toBe('P1');
  const snapshot = call('snapshot').export;
  const restored = nativeClient();
  expect(restored('init', { state: snapshot }).view.competitions[0]).toEqual(event());
  const forged = JSON.parse(snapshot);
  forged.competitions[0].matchIds.push(first.id);
  restored('replace', { data: JSON.stringify(forged) }, false);
  expect(restored('snapshot').export).toEqual(snapshot);
  call('deleteMatch', { id: other.id });
  expect(event().table).toEqual(firstTable);
  const closed = call('finishNight', { id });
  expect(closed.view.competitions[0].finished).toBe(true);
  expect(nativeClient()('init', { state: closed.state }).view.competitions[0].finished).toBe(true);
  const quick = call('create', { repeatId: first.id }).view.match;
  expect(quick.id).not.toBe(first.id);
  expect(quick.participants).toBe(first.participants);
  expect(quick.options).toBe(first.options);
  expect(event().played).toHaveLength(1);
  expect(call('deleteCompetition', { id }).view.matches.length).toBe(2);
});
it.each([
  [
    'azul',
    { p0_track: '60', p0_rows: '1', p1_track: '46', p1_rows: '2', p2_track: '48', p2_rows: '1' },
  ],
  [
    'splendor',
    {
      p0_prestige: '15',
      p1_prestige: '12',
      p2_prestige: '12',
      p1_developments: '8',
      p2_developments: '9',
    },
  ],
  [
    'ticket-to-ride',
    {
      p0_routes: '90',
      p1_routes: '50',
      p1_completed: '2',
      p2_routes: '40',
      p2_completed: '1',
      p2_longest: 'true',
    },
  ],
  ['cabo', { p0: '3', p1: '6', p2: '11' }],
] as const)(
  'uses the %s tiebreak below first place for game nights, Elo and replay',
  (gameId, values) => {
    const { call, play, score } = start('night', 3);
    const { id } = play(gameId);
    if (gameId === 'cabo') score(id, { p0: '10', p1: '95', p2: '90' });
    const after = score(id, values);
    expect(call('match', { id }).view.match.players).toMatchObject([
      { rank: 1 },
      { rank: 2 },
      { rank: 3 },
    ]);
    expect(after.table).toMatchObject([
      { name: 'P0', points: 2, rank: 1 },
      { name: 'P1', points: 1, rank: 2 },
      { name: 'P2', points: 0, rank: 3 },
    ]);
    const next = nativeClient();
    expect(next('init', { state: call('snapshot').export }).view.competitions[0]).toEqual(after);
    expect(next('insights', { action: 'season', gameId }).season.rows).toMatchObject([
      { name: 'P0', rating: 1516 },
      { name: 'P1', rating: 1500 },
      { name: 'P2', rating: 1484 },
    ]);
  },
);

it('keeps seats while exposing final places and tied winners outside a competition', () => {
  const call = openSession();
  const members = addPlayers(call, 4);
  const match = call('create', { gameId: 'azul', members }).view.match;
  expect(match.players[0]).not.toHaveProperty('rank');
  const { view } = call('score', {
    id: match.id,
    action: 'score',
    values: {
      p0_track: '48',
      p0_rows: '1',
      p1_track: '46',
      p1_rows: '2',
      p2_track: '60',
      p2_rows: '1',
      p3_track: '60',
      p3_rows: '1',
    },
  });
  const expected = [
    { name: 'P0', score: '50', rank: 4, winner: false },
    { name: 'P1', score: '50', rank: 3, winner: false },
    { name: 'P2', score: '62', rank: 1, winner: true },
    { name: 'P3', score: '62', rank: 1, winner: true },
  ];
  expect(view.match.players).toMatchObject(expected);
  const restored = nativeClient();
  restored('init', { state: call('snapshot').export });
  expect(restored('match', { id: match.id }).view.match.players).toMatchObject(expected);
});

it('recalculates shared places after correcting the secondary score without changing totals', () => {
  const { call, play, score } = start('night', 3);
  const { id } = play('azul');
  score(id, { p0_track: '60', p1_track: '46', p1_rows: '2', p2_track: '48', p2_rows: '1' });
  const { revision } = call('match', { id }).view.match;
  const { view } = call('correct', { id, revision, sequence: 2, values: { t2: '2' } });
  expect(view.competitions[0].table).toMatchObject([
    { points: 2, rank: 1 },
    { points: 1, rank: 2 },
    { points: 1, rank: 2 },
  ]);
  expect(view.match.players).toMatchObject([
    { score: '60', rank: 1 },
    { score: '50', rank: 2 },
    { score: '50', rank: 2 },
  ]);
});

it.each([
  ['league', 5, 10],
  ['knockout', 5, 4],
  ['groups', 6, 9],
] as const)('schedules and finishes %s with byes and qualification', (format, count, rounds) => {
  const { event, play, score, call } = start(format, count);
  const pairs = new Set<string>();
  for (let i = 0; i < rounds; i++) {
    const before = event();
    expect(before.finished).toBe(false);
    const names = before.next.names;
    expect(new Set(names).size).toBe(2);
    if (format === 'league') pairs.add(names.slice().sort().join());
    const m = play();
    expect(m.players.map((p: { name: string }) => p.name)).toEqual(names);
    score(m.id);
  }
  expect(event().finished).toBe(true);
  if (format === 'league') expect(pairs.size).toBe(rounds);
  else expect(event().champion).toBe(event().table[0].id);
  const copy = nativeClient()('init', { state: call('snapshot').export }).view;
  expect(copy.competitions[0]).toEqual(event());
});
it('replays an elimination draw and preserves a started bracket', () => {
  const { event, play, score, call } = start('knockout');
  const draw = play();
  score(draw.id, { p0_blue: '2', p1_blue: '2' });
  expect(event().next.names.join(' · ')).toBe(draw.participants);
  const first = play();
  score(first.id);
  const second = play();
  score(second.id);
  const final = play();
  call('cancel', { id: final.id });
  expect(event().next.stage).toBe('final');
  call('deleteMatch', { id: first.id }, false);
  expect(event().played).toHaveLength(3);
});
it('validates lineups and rejects malformed tournament imports', () => {
  const { members, call } = start('league');
  for (const [format, ids] of [
    ['groups', members.slice(0, 3)],
    ['bad', members],
    ['night', [members[1], members[1]]],
  ]) {
    call('competition', { format, name: 'Test', members: ids, gameId: 'qwixx' }, false);
  }
  const bad = JSON.parse(call('snapshot').export);
  bad.competitions[0].members[0].id = 'missing';
  call('replace', { data: JSON.stringify(bad) }, false);
});
it('excludes draws from streaks, counts head-to-head form and prefers lower penalty totals', () => {
  const items: MatchResult[] = ['wins', 'wins', 'draws', 'wins', 'wins', 'wins', 'losses'].map(
    (outcome) => ({
      mode: 'individual',
      gameId: 'skyjo',
      gameName: 'Skyjo',
      date: '2026-03-01',
      players: [
        { id: 'p', name: 'P', outcome: outcome as 'wins' | 'draws' | 'losses' },
        { id: 'r', name: 'R', outcome: 'draws' },
      ],
      teams: [],
    }),
  );
  const { forms, rivals } = formByParticipant(
    items,
    'players',
    new Map(items.map((item, i) => [item, { p: 16 - i }])),
  );
  expect(forms.get('p')).toMatchObject({ best: 3, current: 2, bestPoints: 10 });
  expect(rivals.get('p')?.get('r')).toEqual(['wins', 'wins', 'draws', 'wins', 'wins']);
});
it('tests segments, buttons, sound and light without changing a live game', () => {
  const { call, play } = start('night', 2);
  play('darts');
  const previous = call('snapshot').export;
  const info = call('diagnose', { frame: '3.4@4.0@BTN@garbage@' });
  expect(info.hits).toEqual([
    { sector: 20, multiplier: 3 },
    { sector: 25, multiplier: 2 },
  ]);
  expect(info.button).toBe(true);
  expect(info.sound).toBe('doubleBull');
  for (const [frame, code] of [
    ['RED', 1],
    ['BLUE', 5],
    ['READY', 4],
    ['OFF', 0],
  ]) {
    expect(call('diagnose', { frame }).boardWrites).toEqual([Array(20).fill(code)]);
  }
  expect(call('diagnose', { frame: 'TEST' }).sound).toBe('triple');
  expect(call('diagnose', { frame: 'WIN' }).boardWrites.length).toBeGreaterThan(1);
  call('diagnose', { frame: 'x'.repeat(257) }, false);
  expect(call('snapshot').export).toBe(previous);
});

it.each([4, 5, 8, 9, 16])(
  'freezes Swiss rounds, rotates byes and pairs close scores (%i)',
  (count) => {
    const { event, play, score, call } = start('swiss', count);
    const rounds = count > 8 ? 4 : 3;
    const byes = new Set<string>();
    const opponents = new Set<string>();
    for (let round = 1; round <= rounds; round++) {
      const paired = new Set<string>();
      const bye = event().next.bye;
      if (bye) {
        expect(byes.has(bye)).toBe(false);
        byes.add(bye);
        paired.add(bye);
      }
      for (let i = 0; i < Math.floor(count / 2); i++) {
        const { next } = event();
        expect(next.round).toBe(round);
        expect(next.bye).toBe(bye);
        const key = next.names.slice().sort().join();
        expect(opponents.has(key)).toBe(false);
        opponents.add(key);
        if (round === 2 && count === 8)
          expect(
            next.names.every((n: string) => Number(n.slice(1)) % 2 === 0) ||
              next.names.every((n: string) => Number(n.slice(1)) % 2 === 1),
          ).toBe(true);
        for (const name of next.names) {
          expect(paired.has(name)).toBe(false);
          paired.add(name);
        }
        score(play().id);
      }
      expect(paired.size).toBe(count);
    }
    expect(event().finished).toBe(true);
    expect(event().table.reduce((n: number, row: { points: number }) => n + row.points, 0)).toBe(
      3 * Math.ceil(count / 2) * rounds,
    );
    expect(nativeClient()('init', { state: call('snapshot').export }).view.competitions[0]).toEqual(
      event(),
    );
  },
);
it('rotates every partnership once, reuses teams and credits each person including an odd roster', () => {
  const { members, call } = start('league', 5);
  call('competition', { format: 'melee', name: 'Doubles', members, gameId: 'qwixx' }, false);
  call(
    'competition',
    { format: 'melee', name: 'Doubles', members: members.slice(0, 3), gameId: 'petanque' },
    false,
  );
  const id = call('competition', {
    format: 'melee',
    name: 'Doubles',
    members,
    gameId: 'petanque',
  }).savedId;
  const event = () => call('view').view.competitions[0];
  const pairs = new Set<string>(),
    byes = new Set<string>();
  call('team', { name: 'Old friends', members: event().next.pairs[0] });
  for (let i = 0; i < 5; i++) {
    const { next } = event();
    expect(next.round).toBe(i + 1);
    byes.add(next.bye);
    const lineup: string[][] = next.pairs;
    expect(new Set(lineup.flat()).size).toBe(4);
    for (const pair of lineup) pairs.add(pair.slice().sort().join());
    const game = call('create', { competitionId: id, gameId: 'petanque', expected: i }).view.match;
    expect(event().pending).toBe(game.id);
    for (const n of [3, 3, 3, 3, 1])
      call('score', {
        id: game.id,
        action: 'points',
        values: { side: game.players[0].id, points: String(n) },
      });
  }
  expect(byes.size).toBe(5);
  expect(pairs.size).toBe(10);
  expect(call('view').view.teams).toHaveLength(10);
  expect(event().finished).toBe(true);
  expect(event().table).toHaveLength(5);
  for (const person of event().table) {
    expect(person.played).toBe(4);
    expect(person.wins).toBe(2);
    expect(person.points).toBe(person.wins * 3);
  }
  const data = JSON.parse(call('snapshot').export);
  expect(nativeClient()('init', { state: JSON.stringify(data) }).view.competitions[0]).toEqual(
    event(),
  );
  data.competitions[0].members.reverse();
  nativeClient()('init', { state: JSON.stringify(data) }, false);
});
it.each([true, false])(
  'resumes a mêlée with its original opening order (balanced %s)',
  (balanced) => {
    const call = openSession();
    const members = addPlayers(call, 5);
    const gameId = 'darts';
    const competitionId = call('competition', {
      format: 'melee',
      name: 'Doubles',
      members,
      gameId,
    }).savedId;
    const data = JSON.parse(call('snapshot').export);
    expect(data.competitions[0].balancedOpeners).toBe(true);
    if (!balanced) delete data.competitions[0].balancedOpeners;
    call('replace', { data: JSON.stringify(data) });
    const fixture = { competitionId, gameId, values: { start: '101', entry: 'visit' } };
    const first = call('create', { ...fixture, expected: 0 }).view.match;
    expect(first.players[0].name).toBe(balanced ? 'P2 & P3' : 'P4 & P1');
    const resumed = nativeClient();
    const pending = resumed('init', { state: call('snapshot').export }).view.competitions[0];
    expect(pending.pending).toBe(first.id);
    const score = (id: string) =>
      resumed('score', { id, action: 'visit', values: { total: '101' } });
    score(first.id);
    score(resumed('create', { ...fixture, expected: 1 }).view.match.id);
    const state = resumed('snapshot').export;
    const restored = nativeClient()('init', { state }).view.competitions[0];
    expect(restored.next.names[0]).toBe(balanced ? 'P2 & P4' : 'P0 & P3');
  },
);
it('keeps ordered friend groups separate from teams and prunes deleted profiles', () => {
  const { call, members } = start('league', 4);
  call('deleteCompetition', { id: call('view').view.competitions[0].id });
  const group = { name: 'Friday', members: members.slice().reverse() };
  const id = call('friendGroup', group).savedId;
  expect(call('view').view.friendGroups[0]).toEqual({ ...group, id });
  call('friendGroup', { ...group, name: ' friday ' }, false);
  call('friendGroup', { ...group, name: 'Bad', members: [members[2], members[2]] }, false);
  const after = call('friendGroup', { id, name: 'Friends', members }).view;
  expect(after.teams).toHaveLength(0);
  expect(nativeClient()('init', { state: call('snapshot').export }).view.friendGroups).toEqual(
    after.friendGroups,
  );
  call('deletePlayers', { members: members.slice(1) });
  expect(call('view').view.friendGroups[0].members).toEqual(members.slice(0, 1));
  const copy = JSON.parse(call('snapshot').export);
  copy.friendGroups[0].members.push(members[1]);
  nativeClient()('init', { state: JSON.stringify(copy) }, false);
  expect(call('deleteGroup', { id }).view.friendGroups).toEqual([]);
  call('friendGroup', { name: 'Last', members: members.slice(0, 1) });
  expect(call('deletePlayer', { id: members[0] }).view.friendGroups).toEqual([]);
});
it('runs disjoint tables concurrently, keeps scores on release and follows a rematch', () => {
  const { call, members } = start('night', 6);
  const game = (tableName: string, ids: string[], ok = true) =>
    call('create', { tableName, gameId: 'qwixx', members: ids }, ok);
  const first = game('Blue', members.slice(0, 2)).view.match.id;
  game(' Blue ', members.slice(2, 4), false);
  game('Red', members.slice(1, 3), false);
  const a = call('team', { name: 'A', members: members.slice(0, 2) }).savedId;
  const b = call('team', { name: 'B', members: members.slice(2, 4) }).savedId;
  call('create', { tableName: 'Red', gameId: 'petanque', teams: true, members: [a, b] }, false);
  const second = game('Red', members.slice(2, 4)).view.match.id;
  const record = (id: string) => call('match', { id }).view.match;
  const active = () =>
    call('view').view.matches.filter((row: { status: string }) => row.status === 'in_progress');
  expect(active()).toHaveLength(2);
  call('pause', { id: first });
  call('resume', { id: first });
  expect(active()).toHaveLength(2);
  expect(nativeClient()('init', { state: call('snapshot').export }).view.playTables).toEqual(
    call('view').view.playTables,
  );
  call('score', { id: first, action: 'score', values: { p0_blue: '3' } });
  const rematch = call('rematch', { id: first }).view;
  expect(rematch.playTables.find((t: { name: string }) => t.name === 'Blue').matchId).toBe(
    rematch.match.id,
  );
  expect(active()).toHaveLength(2);
  const copy = JSON.parse(call('snapshot').export);
  copy.playTables[1].matchId = copy.playTables[0].matchId;
  nativeClient()('init', { state: JSON.stringify(copy) }, false);
  call('closeTable', { id: second });
  expect(record(second).status).toBe('paused');
  expect(record(first).status).toBe('finished');
  expect(active()).toHaveLength(1);
  call('deleteMatch', { id: rematch.match.id });
  expect(call('view').view.playTables).toEqual([]);
});
it('restores independent GranBoard handoffs after switching tables', () => {
  const { call, members } = start('night', 4);
  const table = (tableName: string, ids: string[]) =>
    call('create', { tableName, gameId: 'darts', members: ids }).view.match.id;
  const one = table('One', members.slice(0, 2));
  call('board', { id: one, frame: '3.4@OUT@OUT@' });
  const two = table('Two', members.slice(2));
  const { state } = call('board', { id: two, frame: 'OUT@OUT@OUT@' });
  const read = nativeClient();
  expect(read('init', { state, matchId: one }).view.match.pendingOwner).toBe(members[0]);
  expect(read('board', { id: two, frame: 'BTN@' }).view.match.pendingOwner).toBeUndefined();
  expect(read('match', { id: one }).view.match.pendingOwner).toBe(members[0]);
  expect(read('score', { id: one, action: 'handoff' }).view.match.pendingOwner).toBeUndefined();
  expect(JSON.parse(read('snapshot').export).tableChanges).toBeUndefined();
});

it('preserves Swiss draws and the unplayed fixtures of a partially completed round', () => {
  const { call, play, event, score } = start('swiss', 6);
  score(play().id, { p0_blue: '5', p1_blue: '5' });
  expect(
    event()
      .table.slice(0, 2)
      .map((p: { points: number }) => p.points),
  ).toEqual([1, 1]);
  const match = play();
  const paused = call('pause', { id: match.id });
  const restored = nativeClient();
  expect(restored('init', { state: paused.state }).view.competitions[0]).toEqual(event());
  restored('resume', { id: match.id });
  const after = restored('score', { id: match.id, action: 'score', values: { p1_blue: '1' } }).view
    .competitions[0];
  expect(after.next.round).toBe(1);
  expect(match.participants).toBe('P2 · P3');
  expect(after.next.names).toEqual(['P4', 'P5']);
});

it('cancels a table awaiting a physical handoff without leaving a stale button lock', () => {
  const { call, members } = start('night', 4);
  const a = call('create', { tableName: 'A', members: members.slice(0, 2), gameId: 'darts' }).view
    .match;
  call('board', { id: a.id, frame: 'OUT@OUT@OUT@' });
  const b = call('create', { tableName: 'B', members: members.slice(2), gameId: 'darts' }).view
    .match;
  call('board', { id: b.id, frame: 'OUT@OUT@OUT@' });
  const { state } = call('cancel', { id: a.id });
  expect(JSON.parse(state).tableChanges).toEqual([{ id: b.id, owner: members[2] }]);
  const restarted = nativeClient();
  expect(restarted('init', { state, matchId: b.id }).view.match.pendingOwner).toBe(members[2]);
  expect(restarted('closeTable', { id: a.id, matchId: b.id }).view.match.pendingOwner).toBe(
    members[2],
  );
  expect(restarted('board', { id: b.id, frame: 'BTN@' }).view.match.pendingOwner).toBeUndefined();
});

it('refuses to reopen a tournament win after the other player was deleted', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const competitionId = call('competition', {
    format: 'league',
    name: 'Duel',
    members,
    gameId: 'petanque',
  }).savedId;
  const { id } = call('create', { competitionId, gameId: 'petanque', expected: 0 }).view.match;
  const end = (points: string) =>
    call('score', { action: 'points', id, values: { side: members[0], points } }).view.match;
  for (let i = 0; i < 4; i++) end('3');
  const won = end('1');
  expect(won.status).toBe('finished');
  call('deletePlayers', { members: members.slice(1) });
  const before = call('snapshot').export;
  call(
    'correct',
    {
      id,
      sequence: won.history.entries[0].sequence,
      revision: won.revision,
      values: { points: '0' },
    },
    false,
  );
  expect(call('snapshot').export).toEqual(before);
});

it('rejects overlapping team members when changing a game night lineup', () => {
  const call = openSession();
  const people = addPlayers(call, 4);
  const [a, b, c] = [
    [0, 1],
    [2, 3],
    [1, 2],
  ].map(
    (pair, i) => call('team', { name: 'Team ' + i, members: pair.map((j) => people[j]) }).savedId,
  );
  const id = call('competition', {
    format: 'night',
    name: 'Friday',
    teams: true,
    members: [a, b],
  }).savedId;
  const before = call('snapshot').export;
  call('changeNight', { id, expected: 0, members: [a, c] }, false);
  expect(call('snapshot').export).toEqual(before);
});

it('creates a fresh pair in a mêlée if its former team was deleted', () => {
  const { event, call, play } = start('melee');
  const members = event().next.pairs[0];
  const team = call('team', { name: 'Deleted', members }).savedId;
  call('deleteTeam', { id: team });
  const match = play('petanque');
  expect(match.players[0].id).not.toBe(team);
  expect(match.players[0].name).not.toBe('Deleted');
});

it('preserves other events when deleting one game night', () => {
  const call = openSession();
  const members = addPlayers(call, 2);
  const make = (name: string) => call('competition', { members, name, format: 'night' }).savedId;
  const one = make('First');
  make('Second');
  expect(call('deleteCompetition', { id: one }).view.competitions).toMatchObject([
    { name: 'Second' },
  ]);
});

it('replays a night with fresh standings and independent editable game settings', () => {
  const { call, id, members, play, score } = start('night', 2);
  const values = { target: '11', boulesPerPlayer: '2' };
  const first = call('create', { competitionId: id, gameId: 'petanque', expected: 0, values }).view
    .match;
  for (let i = 0; i < 6; i++)
    call('score', { id: first.id, action: 'points', values: { side: members[0], points: '2' } });
  score(play().id);
  const latest = { target: '13', boulesPerPlayer: '3' };
  const last = call('create', {
    competitionId: id,
    gameId: 'petanque',
    expected: 2,
    values: latest,
  }).view.match;
  for (let i = 0; i < 5; i++)
    call('score', { id: last.id, action: 'points', values: { side: members[1], points: '3' } });
  const previous = call('finishNight', { id }).view.competitions[0];
  const copy = call('competition', {
    name: 'Saturday',
    members: previous.members,
    format: previous.format,
    repeatId: previous.id,
  }).view.competitions;
  expect(copy[1]).toEqual(previous);
  expect(copy[0].id).not.toBe(previous.id);
  expect(copy[0].played).toEqual([]);
  expect(copy[0].next).toMatchObject({
    ids: members,
    presets: [
      { gameId: 'petanque', values: latest },
      { gameId: 'qwixx', values: {} },
    ],
  });
  expect(copy[0].table).toMatchObject([
    { played: 0, points: 0 },
    { played: 0, points: 0 },
  ]);
  call('deleteCompetition', { id });
  const state = call('snapshot').export;
  const restored = nativeClient();
  expect(restored('init', { state }).view.competitions[0]).toEqual(copy[0]);
  const forged = JSON.parse(state);
  forged.competitions[0].presets[0].values.partyDeck = 'private';
  restored('replace', { data: JSON.stringify(forged) }, false);
  expect(restored('snapshot').export).toEqual(state);
  const replay = restored('create', {
    competitionId: copy[0].id,
    expected: 0,
    ...copy[0].next.presets[0],
  }).view.match;
  expect(replay.options).toEqual(last.options);
  expect(replay.id).not.toEqual(last.id);
});

it('keeps unplayed games and updates only the rules used during a partial replay', () => {
  const { call, id, members, play, score } = start('night', 2);
  score(play().id);
  const startPetanque = (competitionId: string, expected: number, target: string) =>
    call('create', { competitionId, gameId: 'petanque', expected, values: { target } });
  const repeat = (repeatId: string) =>
    call('competition', { name: 'Saturday', members, format: 'night', repeatId }).view
      .competitions[0];
  startPetanque(id, 1, '11');
  const copy = repeat(id);
  startPetanque(copy.id, 0, '13');
  const next = repeat(copy.id);
  expect(next.next.presets).toMatchObject([
    { gameId: 'qwixx', values: {} },
    { gameId: 'petanque', values: { target: '13' } },
  ]);
  expect(copy.next.presets[1].values.target).toBe('11');
});

it('keeps the darts format but excludes an old cork from the new tournament', () => {
  const call = openSession();
  const members = addPlayers(call, 4);
  const event = { format: 'knockout', name: 'Finals', members, gameId: 'darts' };
  const id = call('competition', event).savedId;
  const rules = {
    start: '501',
    doubleOut: 'true',
    entry: 'visit',
    legs: 'bestOf2',
    sets: '2',
    startingRule: 'loser',
  };
  call('create', {
    gameId: 'darts',
    competitionId: id,
    expected: 0,
    values: { ...rules, cork: '2' },
  });
  const copy = call('competition', { ...event, repeatId: id }).view.competitions[0];
  expect(copy.next.presets).toEqual([{ gameId: 'darts', values: rules }]);
  expect(copy.next.ids).toHaveLength(2);
  expect(copy.played).toEqual([]);
});

it.each([
  { gameId: 'skull-king', rules: { advancedCards: 'true', rascal: 'true', suspense: 'true' } },
  {
    gameId: 'yams',
    rules: { fixedFourKind: 'true', joker: 'true', smallStraight: '25', largeStraight: '35' },
  },
  { gameId: 'darts', rules: { legs: '3', sets: '1', entry: 'dart' } },
  { gameId: 'cricket', rules: { cricketPoints: 'false', legs: '2', sets: 'bestOf3' } },
])('restores editable $gameId rules when replaying an event twice', ({ gameId, rules }) => {
  const { call, id, members } = start('night', 2);
  const original = call('create', { competitionId: id, expected: 0, gameId, values: rules }).view
    .match;
  const duplicate = (repeatId: string) =>
    call('competition', {
      name: 'New game night',
      format: 'night',
      members,
      repeatId,
    }).view.competitions[0];
  const event = duplicate(duplicate(id).id);
  expect(event.next.presets).toMatchObject([{ gameId, values: rules }]);
  const replay = call('create', { competitionId: event.id, expected: 0, ...event.next.presets[0] })
    .view.match;
  expect(replay.options).toEqual(original.options);
  expect(replay.suspense).toBe(original.suspense);
});

it('does not inject stale rules when changing the tournament game or reusing an unplayed event', () => {
  const { call, id, members } = start('night', 2);
  const replay = () =>
    call('competition', {
      name: 'League',
      format: 'league',
      gameId: 'yams',
      members,
      repeatId: id,
    }).view.competitions[0];
  expect(replay().next.presets).toBeUndefined();
  call('create', { competitionId: id, gameId: 'petanque', expected: 0, values: { target: '11' } });
  const result = replay();
  expect(result.next.games).toEqual(['yams']);
  expect(result.next.presets).toBeUndefined();
});
