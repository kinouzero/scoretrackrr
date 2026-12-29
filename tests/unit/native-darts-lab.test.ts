import { afterEach, expect, it, vi } from 'vitest';
import { openSession, addPlayers } from '../fixtures/native';
import { trainingProfiles } from '../../src/native/dart-reports';
import { openLibrary, tables } from '../../src/native/library';
import { append, create } from '../../src/native/matches';
import { record } from '../../src/native/fields';

function harness() {
  const send = openSession();
  let data = '';
  function lab(action: string, values: Record<string, string> = {}, ok = true) {
    const res = send('dartsLab', { action, values, data }, ok);
    expect(res.state).toBeUndefined();
    if (res.lab?.data) data = res.lab.data;
    return res.lab?.session;
  }
  function hit(sector: number, multiplier = 1, ok = true) {
    return lab('throw', { sector: String(sector), multiplier: String(multiplier) }, ok);
  }
  function board(frame: string) {
    return lab('board', { frame });
  }
  function match(gameId: string, values: Record<string, string>, teams = false) {
    const pair = addPlayers(send, ['Ada', 'Ben']);
    const members = teams
      ? pair.map(
          (id, i) =>
            send('team', {
              name: 'Team ' + i,
              members: [id, send('player', { name: 'Player ' + i }).savedId],
            }).savedId,
        )
      : pair;
    return send('create', { gameId, members, values, teams }).view.match.id;
  }
  return {
    lab,
    hit,
    board,
    match,
    send,
    save: () => data,
    stats: () => send('dartsLab', { action: 'stats' }).lab.reports,
  };
}
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

it.each([
  ['clock', 1],
  ['doubles', 2],
  ['triples', 3],
] as const)(
  'plays %s in order through the final target and keeps a bed-level heatmap',
  (mode, multiplier) => {
    const { lab, hit } = harness();
    lab('start', { mode });
    expect(hit(2, multiplier).hits).toBe(0);
    let state;
    for (let i = 1; i <= 20; i++) state = hit(i, multiplier);
    if (mode !== 'triples') state = hit(25, multiplier);
    expect(state.status).toBe('won');
    expect(state.distribution[2][multiplier - 1]).toBe(2);
    expect(state.hits).toBe(state.goal);
    hit(1, 1, false);
    expect(lab('undo').status).toBe('active');
  },
);

it('requires a legal checkout in one visit and resets misses and busts', () => {
  const { lab, hit } = harness();
  lab('start', { mode: 'checkout', start: '169' }, false);
  expect(lab('start', { mode: 'checkout', start: '87' }).score).toBe(87);
  expect(hit(17, 3).checkout).toEqual(['D18']);
  expect(hit(12, 3)).toMatchObject({ bust: true, score: 87, used: 0 });
  hit(1);
  hit(0);
  expect(hit(1)).toMatchObject({ score: 87, bust: false, used: 0 });
  hit(17, 3);
  expect(hit(18, 2).status).toBe('won');
});
it('keeps elapsed time across relaunch and never accepts a late dart', () => {
  vi.useFakeTimers();
  const { lab, hit, send, save } = harness();
  const before = send('snapshot').export;
  lab('start', { mode: 'sprint', seconds: '30' });
  expect(hit(20, 3).score).toBe(60);
  vi.advanceTimersByTime(30000);
  const other = harness();
  const restored = other.send('dartsLab', { action: 'resume', data: save() }).lab.session;
  expect(restored).toMatchObject({ status: 'expired', score: 60 });
  hit(20, 1, false);
  expect(send('snapshot').export).toEqual(before);
});

it.each(['sprint', 'lights', 'clock'])(
  'keeps all accepted %s darts when undo races the timer',
  (mode) => {
    vi.useFakeTimers();
    const { lab, hit } = harness();
    lab('start', { mode, seconds: '30' });
    const played = hit(1);
    vi.advanceTimersByTime(30000);
    expect(lab('undo')).toMatchObject({ status: 'expired', darts: 1, score: played.score });
    expect(lab('resume').distribution[1][0]).toBe(1);
  },
);

it('allows the recorded 100th ghost visit to play after a physical 300th dart', () => {
  const { lab, save, send } = harness();
  lab('start', { mode: 'x01', start: '101' });
  // Each earlier button press ended a visit as three misses. Only the last visit scored.
  const data = JSON.stringify({
    ...JSON.parse(save()),
    mode: 'ghost',
    ghost: { cricket: false, points: false, name: 'Ada', visits: [...Array(99).fill([0]), [101]] },
    throws: Array(99).fill(0),
  });
  const last = send('dartsLab', { action: 'board', data, values: { frame: 'OUT@OUT@OUT@' } }).lab;
  expect(last.session).toMatchObject({ darts: 300, waiting: true, status: 'active', visits: 99 });
  const ready = send('dartsLab', { action: 'resume', data: last.data }).lab;
  expect(ready.session).toEqual(last.session);
  for (const action of ['board', 'next']) {
    const result = send('dartsLab', { action, data: ready.data, values: { frame: 'BTN@' } }).lab
      .session;
    expect(result).toMatchObject({
      darts: 300,
      waiting: false,
      status: 'lost',
      visits: 100,
      opponent: 0,
    });
  }
});
it('holds a physical turn until the button, debounces repeats and preserves the bot reply on replay', () => {
  vi.useFakeTimers();
  const { lab, board, hit, send, save } = harness();
  lab('start', { mode: 'x01', start: '501', level: '2' });
  expect(board('3.4@3.4@3.4@3.4@')).toMatchObject({
    waiting: true,
    darts: 3,
    score: 321,
    opponent: 501,
  });
  hit(10, 1, false);
  expect(lab('resume').waiting).toBe(true);
  const played = board('BTN@BTN@');
  expect(played.waiting).toBe(false);
  expect(played.reply).toHaveLength(3);
  expect(played.darts).toBe(3);
  expect(send('dartsLab', { action: 'resume', data: save() }).lab.session).toEqual(played);
  expect(lab('undo')).toMatchObject({ darts: 2, opponent: 501, score: 381 });
  expect(hit(20, 3)).toEqual(played);
  vi.advanceTimersByTime(500);
  expect(board('3.3@BTN@').darts).toBe(6);
  expect(board('OUT@OUT@OUT@').waiting).toBe(true);
  expect(lab('next').waiting).toBe(false);
});
it('plays an entire solo X01 leg and both sides can win', () => {
  const { lab, hit, board } = harness();
  vi.spyOn(Math, 'random').mockReturnValue(0.42);
  lab('start', { mode: 'x01', start: '101', doubleOut: 'true' });
  expect(hit(17, 3).score).toBe(50);
  expect(hit(25, 2)).toMatchObject({ score: 0, status: 'won' });
  lab('start', { mode: 'x01', start: '101', level: '3' });
  let state;
  for (let i = 0; i < 30; i++) {
    board('OUT@OUT@OUT@');
    state = lab('next');
    if (state.status !== 'active') break;
  }
  expect(state.status).toBe('lost');
});
it('undoes early board handoff as one action and keeps previous real misses', () => {
  const { lab, board } = harness();
  lab('start', { mode: 'x01', start: '501' });
  board('OUT@BTN@');
  expect(lab('resume')).toMatchObject({ darts: 3, score: 501 });
  expect(lab('undo')).toMatchObject({ darts: 1, used: 1, score: 501, opponent: 501, reply: [] });
  expect(board('3.4@')).toMatchObject({ darts: 2, score: 441 });
});
it('uses the same physical Cricket lights for closing, inactive and scoring sectors', () => {
  const { lab, send, save } = harness();
  lab('start', { mode: 'cricket' });
  const result = send('dartsLab', { action: 'board', data: save(), values: { frame: '3.4@' } }).lab;
  expect(result.sound).toBe('triple');
  expect(result.boardWrites.slice(0, 3).map((frame: number[]) => frame[19])).toEqual([4, 3, 4]);
  const inactive = send('dartsLab', {
    action: 'throw',
    data: result.data,
    values: { sector: '1', multiplier: '1' },
  }).lab;
  expect(inactive.boardWrites[0][0]).toBe(1);
  const score = send('dartsLab', {
    action: 'throw',
    data: inactive.data,
    values: { sector: '20', multiplier: '1' },
  }).lab;
  expect(score.session.score).toBe(20);
  expect(score.boardWrites[0][19]).toBe(4);
});

it('replaces a canceled X01 celebration with ready lights on undo and reconnection', () => {
  const { lab, board, send, save } = harness();
  lab('start', { mode: 'x01', start: '501' });
  board('3.4@3.4@3.4@');
  const corrected = send('dartsLab', { action: 'undo', data: save() }).lab;
  expect(corrected.session).toMatchObject({ darts: 2, used: 2, score: 381, waiting: false });
  const ready = send('dartsLab', {
    action: 'board',
    data: corrected.data,
    values: { frame: 'READY' },
  }).lab;
  for (const result of [corrected, ready]) {
    expect(result.boardWrites).toEqual([Array(20).fill(4)]);
    expect(result.sound).toBeUndefined();
  }
});
it('plays Cricket using marks and points against a real opponent', () => {
  const { lab, hit } = harness();
  vi.spyOn(Math, 'random').mockReturnValue(0.17);
  lab('start', { mode: 'cricket', level: '1' });
  hit(20, 3);
  expect(hit(20, 3).score).toBe(60);
  for (let i = 19; i >= 15; i--) hit(i, 3);
  hit(25, 2);
  expect(hit(25)).toMatchObject({ status: 'won', marks: [3, 3, 3, 3, 3, 3, 3] });
});
it('varies opponent accuracy by level without altering the opening player or physical scores', () => {
  const { lab, hit } = harness();
  vi.spyOn(Math, 'random').mockReturnValue(0.17);
  const opponent = (level: string) => {
    lab('start', { mode: 'x01', start: '501', level });
    expect(hit(20)).toMatchObject({ score: 481, opponent: 501 });
    hit(20);
    return hit(20);
  };
  const novice = opponent('1');
  const expert = opponent('3');
  expect(novice.score).toBe(expert.score);
  expect(expert.opponent).toBeLessThan(novice.opponent);
});
it('respects double-out and lets the computer recover from an unreachable finish', () => {
  const { lab, hit } = harness();
  vi.spyOn(Math, 'random').mockReturnValue(0.75);
  lab('start', { mode: 'x01', start: '101', doubleOut: 'true', level: '2' });
  let state;
  for (let turn = 0; turn < 30; turn++) {
    hit(0);
    hit(0);
    state = hit(0);
    expect(state.opponent).not.toBe(1);
    if (state.status !== 'active') break;
  }
  expect(state).toMatchObject({ status: 'lost', opponent: 0 });
  expect(state.reply.at(-1)).toMatch(/^D/);
});
it('ends an exceptionally long practice at the limit and can still undo and resume', () => {
  const { send, lab, save } = harness();
  lab('start', { mode: 'clock' });
  const data = JSON.stringify({ ...JSON.parse(save()), throws: Array(299).fill(1) });
  const end = send('dartsLab', { action: 'board', data, values: { frame: 'OUT@OUT@' } });
  expect(end.lab.session).toMatchObject({ status: 'limit', darts: 300 });
  const result = send('dartsLab', { action: 'undo', data: end.lab.data });
  expect(result.lab.session).toMatchObject({ status: 'active', darts: 299, waiting: false });
});
it('rejects invalid practice memory, goals, levels and nonphysical hits', () => {
  const { lab, hit, send, save } = harness();
  lab('start', { mode: 'unknown' }, false);
  lab('start', { mode: 'clock', level: '0' }, false);
  lab('start', { mode: 'clock', seconds: '-1' }, false);
  lab('start', { mode: 'clock' });
  hit(25, 3, false);
  hit(0, 3, false);
  lab('throw', { sector: '', multiplier: '1' }, false);
  lab('undo', {}, false);
  lab('next', {}, false);
  lab('invalid', {}, false);
  const restored = JSON.parse(save());
  send(
    'dartsLab',
    { data: JSON.stringify({ ...restored, deadline: -1 }), action: 'resume' },
    false,
  );
  for (const throws of [[2], [11.3], Array(305).fill(11)])
    send('dartsLab', { data: JSON.stringify({ ...restored, throws }), action: 'resume' }, false);
  expect(lab('resume').darts).toBe(0);
});
it('counts whole visits for PPR without inventing any sectors, darts or double-out opportunities', () => {
  const { send, stats, match } = harness();
  const id = match('darts', { start: '101', entry: 'visit' });
  send('score', { id, action: 'visit', values: { total: '101' } });
  const [ada] = stats();
  expect(ada).toMatchObject({ ppr: 101, darts: 0, bestFinish: 101, attempts: 0 });
  expect(new Set(ada.distribution.flat())).toEqual(new Set([0]));
});
it('weights visits rather than match averages and bounds the trend to the eight latest matches', () => {
  const { send, stats } = harness();
  const members = addPlayers(send, ['Ada', 'Ben']);
  for (let i = 0; i < 9; i++) {
    const values = { start: '101', entry: 'visit' };
    const id = send('create', { gameId: 'darts', members, values }).view.match.id;
    const play = (total: string) => send('score', { id, action: 'visit', values: { total } });
    if (i === 8) {
      play('120'); // Two T20s bust immediately. A zero-point visit still counts.
      play('0');
    }
    play('101');
  }
  const [ada] = stats();
  expect(ada).toMatchObject({ ppr: 90.9, pprTrend: [101, 101, 101, 101, 101, 101, 101, 50.5] });
  expect(stats()[0]).toEqual(ada);
});
it('excludes discarded impacts and counts double-out chances, visit totals and finishes accurately', () => {
  const { send, stats, match } = harness();
  const id = match('darts', { start: '101', doubleOut: 'true' });
  send('board', { id, frame: '3.4@' });
  expect(stats()).toEqual([]);
  send('undo', { id });
  send('board', { id, frame: '10.0@OUT@4.0@' });
  const [ada] = stats();
  expect(ada).toMatchObject({
    name: 'Ada',
    ppr: 101,
    pprTrend: [101],
    bestFinish: 101,
    bestVisit: 101,
    attempts: 2,
    finishes: 1,
    darts: 3,
    misses: 1,
    triples: 1,
    doubles: 1,
  });
  expect(ada.distribution[21]).toEqual([0, 1, 0]);
  expect(ada.distribution[20]).toEqual([0, 0, 0]);
  expect(ada.mpr).toBeUndefined();
  send('deleteMatch', { id });
  expect(stats()).toEqual([]);
});
it.each([
  ['true', 7.5],
  ['false', 6],
] as const)(
  'attributes effective marks to the Cricket teammate with points set to %s',
  (cricketPoints, mpr) => {
    const { send, stats, match } = harness();
    const id = match('cricket', { cricketPoints }, true);
    const frame = (frame: string) => send('board', { id, frame });
    for (const visit of [
      '3.4@3.4@6.0@',
      'OUT@OUT@OUT@',
      '1.4@10.0@11.3@',
      'OUT@OUT@OUT@',
      '3.1@8.0@4.0@',
    ]) {
      frame(visit);
      const view = send('match', { id }).view.match;
      if (view.status !== 'finished') send('score', { id, action: 'handoff' });
    }
    const rows = stats();
    const get = (name: string) => rows.find((p: { name: string }) => p.name === name);
    expect(get('Ada')).toMatchObject({ darts: 6, mpr, mprTrend: [mpr] });
    expect(get('Player 0')).toMatchObject({ darts: 3, mpr: 9 });
    expect(get('Ben')).toMatchObject({ misses: 3, mpr: 0 });
  },
);

it('runs a timed light challenge with a single different target on every dart', () => {
  vi.useFakeTimers();
  const { lab, hit, board, send, save } = harness();
  lab('start', { mode: 'lights', seconds: '0' }, false);
  vi.spyOn(Math, 'random').mockReturnValue(0);
  const started = lab('start', { mode: 'lights', seconds: '30' });
  const ready = send('dartsLab', { action: 'board', data: save(), values: { frame: 'READY' } }).lab;
  expect(ready.boardWrites).toHaveLength(1);
  expect(ready.boardWrites[0].filter(Boolean)).toHaveLength(1);
  expect(ready.boardWrites[0][Number(started.target) - 1]).toBe(3);
  const next = hit(Number(started.target), 3);
  expect(next).toMatchObject({ score: 1, hits: 1, darts: 1 });
  expect(next.target).not.toBe(started.target);
  expect(lab('resume')).toEqual(next);
  expect(lab('undo')).toEqual(started);
  expect(hit(Number(started.target), 3)).toEqual(next);
  expect(board('OUT@OUT@')).toMatchObject({ score: 1, waiting: true, target: '' });
  const after = board('BTN@');
  expect(Number(after.target)).toBeGreaterThan(0);
  vi.advanceTimersByTime(30000);
  expect(board('3.4@')).toMatchObject({ score: 1, darts: 3, status: 'expired' });
  hit(1, 1, false);
});

it('builds a two-pass coaching round from missed one-dart checkouts and less frequent sectors', () => {
  const { lab, hit, match, send } = harness();
  const id = match('darts', { start: '101', doubleOut: 'true' });
  lab('start', { mode: 'coach', coach: 'missing' }, false);
  send('board', { id, frame: '10.0@OUT@4.0@' });
  const plans = send('dartsLab', { action: 'plans' }).lab;
  const [ada] = plans.coaches;
  expect(ada).toMatchObject({ name: 'Ada' });
  expect(ada.targets[0]).toMatchObject({ sector: 25, multiplier: 2, attempts: 2, missed: 1 });
  expect(ada.targets.slice(1)).toHaveLength(3);
  expect(ada.targets.slice(1).every((t: { hits: number }) => t.hits === 0)).toBe(true);
  const state = lab('start', { mode: 'coach', coach: ada.id });
  expect(state).toMatchObject({ target: 'DBull', goal: 8, source: 'Ada' });
  expect(hit(25)).toMatchObject({ hits: 0, target: 'DBull' });
  let result;
  for (const target of [...ada.targets, ...ada.targets])
    result = hit(target.sector, target.multiplier === 2 ? 2 : 3);
  expect(result).toMatchObject({ status: 'won', hits: 8, darts: 9 });
});

it('replays a recorded X01 winning leg visit by visit, preserving totals through undo and source deletion', () => {
  const { lab, board, match, send } = harness();
  const id = match('darts', { start: '101', entry: 'visit' });
  const play = (total: string) => send('score', { id, action: 'visit', values: { total } });
  play('120');
  play('10');
  play('40');
  play('0');
  expect(send('dartsLab', { action: 'plans' }).lab.ghosts).toEqual([]);
  play('61');
  const plans = send('dartsLab', { action: 'plans' }).lab;
  const [ghost] = plans.ghosts;
  expect(ghost).toMatchObject({ name: 'Ada', start: 101, cricket: false, leg: 1, count: 3 });
  expect(plans.coaches).toEqual([]);
  expect(ghost.visits).toBeUndefined();
  lab('start', { mode: 'ghost', ghost: ghost.id, seconds: '30' }, false);
  expect(
    lab('start', { mode: 'ghost', ghost: ghost.id, start: '701', doubleOut: 'true' }),
  ).toMatchObject({
    source: 'Ada',
    score: 101,
    opponent: 101,
    doubleOut: false,
    visitCount: 3,
  });
  const reply = () => {
    expect(board('OUT@OUT@OUT@').waiting).toBe(true);
    return lab('next');
  };
  expect(reply()).toMatchObject({ visits: 1, reply: ['0'], opponent: 101 });
  expect(reply()).toMatchObject({ visits: 2, reply: ['40'], opponent: 61 });
  send('deleteMatch', { id });
  expect(lab('resume')).toMatchObject({ visits: 2, opponent: 61 });
  expect(reply()).toMatchObject({ status: 'lost', opponent: 0, visits: 3 });
  expect(lab('undo')).toMatchObject({ status: 'active', opponent: 61, visits: 2 });
  lab('start', { mode: 'ghost', ghost: ghost.id }, false);
});

it('replays each Cricket dart from a team leg with its original scoring rules', () => {
  const { lab, board, match, send } = harness();
  const id = match('cricket', { cricketPoints: 'true' }, true);
  for (const frame of [
    '3.4@3.4@6.0@',
    'OUT@OUT@OUT@',
    '1.4@10.0@11.3@',
    'OUT@OUT@OUT@',
    '3.1@8.0@4.0@',
  ]) {
    send('board', { id, frame });
    if (send('match', { id }).view.match.status !== 'finished')
      send('score', { id, action: 'handoff' });
  }
  const [ghost] = send('dartsLab', { action: 'plans' }).lab.ghosts;
  expect(ghost).toMatchObject({ name: 'Team 0', cricket: true, points: true, count: 3 });
  expect(lab('start', { mode: 'ghost', ghost: ghost.id })).toMatchObject({
    game: 'cricket',
    cricketPoints: true,
  });
  const reply = () => {
    board('OUT@OUT@OUT@');
    return lab('next');
  };
  expect(reply()).toMatchObject({ visits: 1, opponent: 60, reply: ['T20', 'T20', 'T19'] });
  expect(reply().visits).toBe(2);
  expect(reply()).toMatchObject({ status: 'lost', opponentMarks: [3, 3, 3, 3, 3, 3, 3] });
  lab('start', { mode: 'ghost', ghost: ghost.id });
  board('3.4@3.4@3.4@');
  // The new opponent closed 20 first. The same three darts now earn the ghost no points.
  expect(lab('next')).toMatchObject({ score: 120, opponent: 0, reply: ['T20', 'T20', 'T19'] });
  reply();
  expect(reply()).toMatchObject({ status: 'draw', visits: 3 });
});

it('resumes a disconnected ghost manually without consuming an active match handoff', () => {
  const { lab, board, match, send, hit } = harness();
  const source = match('darts', { start: '101', doubleOut: 'true' });
  send('board', { id: source, frame: '10.0@4.0@' });
  const [recording] = send('dartsLab', { action: 'plans' }).lab.ghosts;
  lab('start', { mode: 'ghost', ghost: recording.id });
  const held = board('3.4@OUT@OUT@');
  expect(held).toMatchObject({ score: 41, waiting: true, visits: 0 });
  const members = send('view').view.players.map((player: { id: string }) => player.id);
  const id = send('create', { gameId: 'darts', members, values: { start: '501' } }).view.match.id;
  const live = send('board', { id, frame: '3.4@OUT@OUT@' });
  send('init', { state: live.state });
  const before = send('snapshot').export;
  expect(lab('resume')).toEqual(held);
  lab('board', { frame: 'BTN@' }, false);
  expect(lab('next')).toMatchObject({ status: 'lost', visits: 1 });
  expect(lab('undo')).toMatchObject({ status: 'active', visits: 0, darts: 2 });
  expect(hit(0)).toMatchObject({ status: 'lost', visits: 1 });
  expect(send('snapshot').export).toEqual(before);
  const pending = send('match', { id }).view.match;
  expect(pending.pendingOwner).toBe(members[0]);
  expect(pending.players[0].score).toBe('441');
  expect(send('board', { id, frame: 'BTN@' }).view.match.pendingOwner).toBeUndefined();
});

it('splits a multi-leg match into independent recordings with the same double-out rule', () => {
  const { match, send, lab, hit, save } = harness();
  const id = match('darts', { start: '101', legs: 'bestOf2', doubleOut: 'true' });
  const board = (frame: string) => send('board', { id, frame });
  board('10.0@4.0@');
  board('BTN@');
  board('OUT@OUT@OUT@');
  send('score', { id, action: 'handoff' });
  board('10.0@OUT@4.0@');
  const { ghosts, coaches } = send('dartsLab', { action: 'plans' }).lab;
  expect(ghosts).toMatchObject([
    { leg: 2, count: 1, name: 'Ada' },
    { leg: 1, count: 1, name: 'Ada' },
  ]);
  expect(coaches[0].targets[0]).toMatchObject({ sector: 25, attempts: 3, missed: 1 });
  expect(lab('start', { mode: 'ghost', ghost: ghosts[1].id })).toMatchObject({
    doubleOut: true,
    score: 101,
  });
  const saved = JSON.parse(save());
  for (const visits of [[], [[]], [[101.5]], [[101], [0]], [[1, 2, 3]], [[-2]], [[170]]]) {
    send(
      'dartsLab',
      { action: 'resume', data: JSON.stringify({ ...saved, ghost: { ...saved.ghost, visits } }) },
      false,
    );
  }
  hit(0);
  hit(0);
  expect(hit(0)).toMatchObject({ status: 'lost', opponent: 0, reply: ['101'] });
  lab('start', { mode: 'ghost', ghost: ghosts[1].id });
  hit(17, 3);
  expect(hit(25, 2)).toMatchObject({ status: 'won', score: 0, opponent: 101, visits: 0 });
});

it('raises the required ring and LED color after three and six successful hits, including after undo', () => {
  const { lab, hit, save, send } = harness();
  let round = lab('start', { mode: 'lights', seconds: '60' });
  const color = () =>
    send('dartsLab', {
      action: 'board',
      data: save(),
      values: { frame: 'READY' },
    }).lab.boardWrites[0].filter(Boolean);
  expect(color()).toEqual([3]);
  for (let i = 0; i < 3; i++) round = hit(Number(round.target));
  expect(round.target).toMatch(/^D\d+$/);
  expect(color()).toEqual([4]);
  round = hit(Number(round.target.slice(1)), 1);
  expect(round.hits).toBe(3);
  for (let i = 0; i < 3; i++) round = hit(Number(round.target.slice(1)), 2);
  expect(round.target).toMatch(/^T\d+$/);
  expect(color()).toEqual([6]);
  const top = round;
  round = lab('undo');
  expect(round.target).toMatch(/^D\d+$/);
  expect(hit(Number(round.target.slice(1)), 2)).toEqual(top);
  round = hit(Number(top.target.slice(1)), 2);
  expect(round.score).toBe(6);
  expect(hit(Number(round.target.slice(1)), 3).hits).toBe(7);
});

it.each(['x01', 'cricket', 'lights', 'checkout'])(
  'produces identical %s scores, LEDs and sounds with uninterrupted play and a fresh engine',
  (mode) => {
    vi.useFakeTimers();
    const warm = harness();
    warm.lab('start', { mode });
    let data = warm.save();
    for (const [action, values] of [
      ['throw', { sector: '1', multiplier: '1' }],
      ['board', { frame: 'OUT@3.4@' }],
      ['board', { frame: 'BTN@' }],
      ['undo', {}],
      ['board', { frame: 'READY' }],
      ['board', { frame: '3.4@' }],
      ['board', { frame: 'BTN@' }],
      ['throw', { sector: '25', multiplier: '1' }],
    ] as const) {
      vi.advanceTimersByTime(600);
      const request = { action, values, data };
      const result = warm.send('dartsLab', request).lab;
      expect(result).toEqual(harness().send('dartsLab', request).lab);
      data = result.data;
    }
  },
);

it('keeps alternate branches and rejected corrections independent of a live practice session', () => {
  const { lab, hit, save, send } = harness();
  lab('start', { mode: 'clock' });
  const first = hit(1);
  const branch = save();
  const original = hit(2);
  hit(25, 3, false);
  expect(lab('resume')).toEqual(original);
  expect(send('dartsLab', { action: 'resume', data: branch }).lab.session).toEqual(first);
  const alternate = send('dartsLab', {
    action: 'throw',
    data: branch,
    values: { sector: '3', multiplier: '1' },
  }).lab.session;
  expect(alternate).toMatchObject({ hits: 1, darts: 2, target: '2' });
  expect(lab('resume')).toEqual(original);
});

it('updates the coach and charts after library edits while preserving historical opponent names', () => {
  const { send, match, stats } = harness();
  const id = match('darts', { start: '101', doubleOut: 'true' });
  const play = (sector: number, multiplier = 1) =>
    send('score', {
      id,
      action: 'dart',
      values: {
        sector: String(sector),
        multiplier: String(multiplier),
      },
    });
  play(17, 3);
  play(10);
  play(0);
  play(0);
  play(0);
  play(0);
  play(0);
  play(20, 2);
  const plans = () => send('dartsLab', { action: 'plans' }).lab;
  const [ada] = stats();
  expect(ada).toMatchObject({ name: 'Ada', ppr: 50.5, attempts: 4, finishes: 1 });
  const coach = plans().coaches[0];
  expect(coach.targets.slice(0, 2)).toMatchObject([
    { sector: 20, multiplier: 2, attempts: 3, missed: 2 },
    { sector: 25, multiplier: 2, attempts: 1, missed: 1 },
  ]);
  send('player', { id: ada.id, name: 'Alice' });
  expect(stats()[0]).toMatchObject({ name: 'Alice', attempts: 4 });
  expect(plans().coaches[0].name).toBe('Alice');
  expect(plans().ghosts[0].name).toBe('Ada');
  send('deleteMatch', { id });
  expect(plans()).toEqual({ coaches: [], ghosts: [] });
  expect(stats()).toEqual([]);
});

it('ignores unknown notifications during a practice visit', () => {
  const { board, lab } = harness();
  const started = lab('start', { mode: 'clock' });
  expect(board('NOISE@')).toEqual(started);
});

it('rejects a partial intermediate Cricket recording and stops at the actual winning dart on replay', () => {
  const { lab, save, send } = harness();
  lab('start', { mode: 'cricket' });
  const replay = (visits: number[][], ok = true) => {
    const data = JSON.stringify({
      ...JSON.parse(save()),
      mode: 'ghost',
      ghost: { cricket: true, points: true, name: 'Ada', visits },
      throws: [0, 0, 0],
    });
    return send('dartsLab', { action: 'resume', data }, ok).lab?.session;
  };
  replay(
    [
      [203, 193],
      [183, 173, 163],
      [153, 252, 251],
    ],
    false,
  );
  expect(
    replay([
      [203, 193, 183],
      [173, 163, 153],
      [252, 251, 203],
    ]),
  ).toMatchObject({ status: 'lost', opponent: 0, reply: ['DBull', 'Bull'] });
});

// These saved seeds reproduce distinct misses without any dependency on random test order.
it.each([
  { seed: 7, remaining: 24, reply: ['T17', 'Bull', '1'] },
  { seed: 15, remaining: 40, reply: ['T17', '7', '3'] },
])(
  'leaves a double on the next visit after missing the bull (seed $seed)',
  ({ seed, remaining, reply }) => {
    const { lab, save, send } = harness();
    lab('start', { mode: 'x01', start: '101', doubleOut: 'true', level: '3' });
    const data = JSON.stringify({ ...JSON.parse(save()), seed, throws: [0] });
    expect(send('dartsLab', { action: 'resume', data }).lab.session).toMatchObject({
      status: 'active',
      opponent: remaining,
      reply,
    });
  },
);

it.each([
  { seed: 8, turns: [0, 0, 0], first: 'DBull', status: 'lost' },
  { seed: 19, turns: [0, 0, 0], first: '6', status: 'active' },
  { seed: 102, turns: [0, 0, 0], first: 'Bull', status: 'active' },
  { seed: 88175, turns: [0], first: 'T5', status: 'active' },
])(
  'replays the same Cricket opponent visit after restart (seed $seed)',
  ({ seed, turns, first, status }) => {
    const { lab, save, send } = harness();
    lab('start', { mode: 'cricket', level: '3' });
    const data = JSON.stringify({ ...JSON.parse(save()), seed, throws: turns });
    const result = send('dartsLab', { action: 'resume', data }).lab.session;
    expect(result.reply[0]).toBe(first);
    expect(result.status).toBe(status);
  },
);

it('scores on an open high-value bed while trailing in Cricket', () => {
  const { lab, save, send } = harness();
  lab('start', { mode: 'cricket', level: '3' });
  const data = JSON.stringify({ ...JSON.parse(save()), seed: 8, throws: [193, 193, 1] });
  expect(send('dartsLab', { action: 'resume', data }).lab.session).toMatchObject({
    score: 57,
    opponent: 60,
    reply: ['T20', 'T20', 'T19'],
  });
});

it('keeps long winning legs in reports but omits them from the limited ghost recordings', () => {
  const { send, match } = harness();
  const id = match('darts', { start: '101', entry: 'visit' });
  const lib = openLibrary(send('snapshot').export);
  const current = tables(lib).matches.find((m) => m.id === id)!;
  const players = current.playersSnapshot;
  const actions = Array.from({ length: 201 }, (_, i) =>
    record(players[i % 2]!.id, { total: i === 200 ? 101 : 0, checkout: 0 }),
  );
  append(lib, current, actions);
  const { reports, ghosts, coaches } = trainingProfiles(lib);
  expect(reports[0]).toMatchObject({ name: 'Ada', bestFinish: 101, ppr: 1 });
  expect(ghosts).toEqual([]);
  expect(coaches).toEqual([]);
});

it('orders equal missed doubles by attempts and keeps historical names after profile deletion', () => {
  const { send, stats, match } = harness();
  const id = match('darts', { start: '101', doubleOut: 'true' });
  for (const [sector, multiplier] of [
    [20, 3],
    [1, 1],
    [2, 1],
    [0, 1],
    [0, 1],
    [0, 1],
    [0, 1],
    [19, 2],
  ]) {
    send('score', {
      action: 'dart',
      id,
      values: { sector: String(sector), multiplier: String(multiplier) },
    });
  }
  const player = stats()[0];
  send('deletePlayers', { members: [player.id] });
  const { coaches } = send('dartsLab', { action: 'plans' }).lab;
  expect(coaches[0].name).toBe('Ada');
  expect(coaches[0].targets.slice(0, 2)).toMatchObject([
    { sector: 20, missed: 1, attempts: 1 },
    { sector: 19, missed: 1, attempts: 2 },
  ]);
});

it('limits Cricket trends to eight matches while preserving overall MPR', () => {
  const { send } = harness();
  const members = addPlayers(send, ['Ada', 'Ben']);
  const lib = openLibrary(send('snapshot').export);
  for (let i = 0; i < 9; i++) {
    const m = create(lib, 'cricket', false, members, { cricketPoints: 'false' });
    const hit = (sector: number) =>
      record(members[0]!, { sector, multiplier: sector === 25 ? 1 : 3 });
    const misses = [0, 1, 2].map(() => record(members[1]!, { sector: 0, multiplier: 1 }));
    const actions = [
      hit(20),
      hit(19),
      hit(18),
      ...misses,
      hit(17),
      hit(16),
      hit(15),
      ...misses,
      hit(25),
      hit(25),
      hit(25),
    ];
    append(lib, m, actions);
  }
  const { reports } = trainingProfiles(lib);
  expect(reports[0]).toMatchObject({ name: 'Ada', mpr: 7, darts: 81, mprTrend: Array(8).fill(7) });
});
