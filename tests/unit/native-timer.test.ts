import { afterEach, expect, it, vi } from 'vitest';
import { nativeClient, addPlayers } from '../fixtures/native';
import type { detail } from '../../src/native/matches';

type Match = ReturnType<typeof detail>;
const actions = (m: Match) => m.actions.map(({ id }) => id);
const active = (m: Match) => m.players.find((row) => row.active);

function game() {
  vi.useFakeTimers();
  vi.setSystemTime(new Date('2026-03-07T23:59:58Z'));
  const request = nativeClient();
  let saved: string;
  const call = (op: string, args: Record<string, unknown> = {}) => {
    const reply = request(op, args);
    if (reply.state) saved = reply.state;
    return reply;
  };
  call('init');
  addPlayers(call, ['Alice', 'Bob', 'Cora', 'Dan']);
  const ids = (rows: { id: string }[]) => rows.map(({ id }) => id);
  const players = ids(call('view').view.players);
  call('team', { name: 'Blue', members: players.slice(0, 2) });
  const members = ids(call('team', { name: 'Red', members: players.slice(2) }).view.teams);
  const match: Match = call('create', {
    gameId: 'times-up',
    teams: true,
    members,
    values: { durationSeconds: '12', cardCount: '3' },
  }).view.match;
  const { id } = match;
  const play = (op: string, args: Record<string, unknown> = {}): Match =>
    call(op, { id, ...args }).view.match;
  const timer = (action: string) => play('score', { action });
  const score = (points: number) =>
    play('score', { action: 'score', values: { points: String(points) } });
  const reopen = () => {
    call('init', { state: saved });
    return play('match');
  };
  return { match, play, timer, score, reopen };
}

afterEach(() => {
  vi.useRealTimers();
});

it('freezes the fractional second across match pause and resumes only on explicit timer start', () => {
  const { match, play, timer, score } = game();
  expect(match.hint).toBe('3 cards remaining');
  const started = timer('startTimer');
  expect(started.actions.find((a) => a.id === 'score')?.fields[0]).toMatchObject({
    min: 0,
    max: 3,
    value: '',
  });
  vi.advanceTimersByTime(4500);
  expect(play('pause').seconds).toBe(8);
  vi.advanceTimersByTime(30000);
  const resumed = play('resume');
  expect(resumed.timer).toBeUndefined();
  expect(resumed.seconds).toBe(8);
  expect(active(resumed)?.member).toBe('Alice');
  expect(timer('startTimer').deadline).toBe(Date.now() + 7500);
  vi.advanceTimersByTime(7500);
  const expired = play('match');
  expect(expired.timer).toBe(0);
  expect(expired.hint).toBe('3 cards remaining · Time’s up!');
  expect(actions(expired)).toEqual(['score', 'resetTimer']);
  expect(active(score(0))?.member).toBe('Cora');
  const corrected = play('undo');
  expect(corrected.seconds).toBe(0);
  expect(actions(corrected)).toEqual(['score', 'resetTimer']);
});

it.each(['score', 'resetTimer'])(
  'restores a stopped timer with the exact time left when undoing %s',
  (action) => {
    const { play, timer, score, reopen } = game();
    const started = timer('startTimer');
    vi.advanceTimersByTime(4500);
    const next = action === 'score' ? score(3) : timer(action);
    expect(started.latestIsScore).toBe(false);
    expect(next.latestIsScore).toBe(action === 'score');
    expect(next.history.total).toBe(started.history.total + 1);
    expect(next.seconds).toBe(12);
    if (action === 'score') expect(next.round).toContain('Round 2');
    vi.advanceTimersByTime(30000);
    const undone = play('undo');
    expect(undone.latestIsScore).toBe(false);
    expect(undone.round).toContain('Round 1');
    expect(undone.seconds).toBe(8);
    expect(undone.deadline).toBeUndefined();
    expect(active(undone)?.member).toBe('Alice');
    vi.advanceTimersByTime(30000);
    expect(reopen().seconds).toBe(8);
    expect(timer('startTimer').deadline).toBe(Date.now() + 7500);
    expect(play('undo').seconds).toBe(8);
    const initial = play('undo');
    expect(initial.canUndo).toBe(false);
    expect(actions(initial)).toEqual(['startTimer']);
  },
);

it('keeps cancelled matches stable after the original deadline', () => {
  const { play, timer } = game();
  timer('startTimer');
  const cancelled = play('cancel');
  vi.advanceTimersByTime(30000);
  expect(play('match').hint).toBe(cancelled.hint);
  expect(cancelled.seconds).toBeUndefined();
});

it('provides a fresh clock at every new round and none after the last round', () => {
  const { timer, score } = game();
  for (let round = 1; round <= 3; round++) {
    timer('startTimer');
    const end = score(3);
    if (round < 3) {
      expect(end.seconds).toBe(12);
      expect(end.deadline).toBeUndefined();
    } else {
      expect(end.status).toBe('finished');
      expect(end.seconds).toBeUndefined();
      expect(end.hint).toBe('');
    }
  }
});

it('resumes with the time actually left when undoing a manual pause, even after an earlier break', () => {
  const { play, timer, score, reopen } = game();
  timer('startTimer');
  vi.advanceTimersByTime(2500);
  timer('pauseTimer');
  vi.advanceTimersByTime(15000);
  timer('startTimer');
  vi.advanceTimersByTime(2000);
  timer('pauseTimer');
  score(1);
  vi.advanceTimersByTime(40000);
  const stopped = play('undo');
  expect(stopped.seconds).toBe(8);
  expect(stopped.deadline).toBeUndefined();
  const resumed = play('undo');
  expect(resumed.deadline).toBe(Date.now() + 7500);
  vi.advanceTimersByTime(1000);
  expect(reopen().timer).toBe(7);
  const previous = play('undo');
  expect(previous.seconds).toBe(10);
  expect(previous.timer).toBeUndefined();
});

it('does not group two independent manual pauses and undos made within one millisecond', () => {
  const { play, timer } = game();
  timer('startTimer');
  timer('pauseTimer');
  play('undo');
  timer('pauseTimer');
  expect(play('undo').timer).toBe(12);
});
