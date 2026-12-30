import { expect, it, vi } from 'vitest';
import { nativeClient, addPlayers } from '../fixtures/native';
import { withinUtf8Limit } from '#lib/storage/backup';

function harness() {
  const run = nativeClient('fr');
  let base = 0;
  let previous: Record<string, unknown> = {};
  function call(op: string, input: Record<string, unknown> = {}, ok = true) {
    const reply = run(op, { base, ...input }, ok);
    if (reply.view || reply.patch) {
      expect(reply.base).toBe(base + 1);
      previous = reply.view ?? { ...previous, ...reply.patch };
      base = reply.base;
    } else {
      expect(reply.base).toBeUndefined();
    }
    return reply;
  }
  // Request the same scorecard through the original full-view contract.
  const check = (id: string) => {
    const actual = previous;
    expect(call('match', { id, base: -1 }).view).toEqual(actual);
  };
  call('init');
  const members = addPlayers(call, ['A', 'B', 'C', 'D']);
  return { call, check, members };
}

it('reconstructs the same visible rows after scoring, switching tables and undoing', () => {
  const { call, check, members } = harness();
  const id = call('create', { gameId: 'darts', members: members.slice(0, 2), tableName: 'One' })
    .view.match.id;
  const other = call('create', { gameId: 'petanque', members: members.slice(2), tableName: 'Two' })
    .view.match.id;
  const open = call('match', { id });
  expect(open.view).toBeUndefined();
  expect(Object.keys(open.patch)).toEqual(['match']);
  const ready = call('board', { id, frame: 'READY' });
  expect(Object.keys(ready.patch)).toEqual(['match']);
  expect(ready.boardWrites.length).toBeGreaterThan(0);
  call('snapshot');
  call('score', { id, action: 'invalid' }, false);
  const dart = call('board', { id, frame: '3.4@' });
  expect(dart.patch.matches.find((m: { id: string }) => m.id === id).liveScores[0]).toBe(241);
  expect(dart.patch.competitions).toBeUndefined();
  expect(JSON.parse(dart.state).base).toBeUndefined();
  check(id);
  expect(call('undo', { id }).patch.match.players[0].score).toBe('301');
  check(id);
  call('match', { id: other });
  check(other);
  expect(call('pause', { id }).view.matches).toBeDefined();
});

it('sends one moved match with the right position and refreshes the full view on a stale base', () => {
  const { call, members } = harness();
  const first = call('create', { gameId: 'darts', members: members.slice(0, 2), tableName: '1' })
    .view.match;
  const next = call('create', { gameId: 'darts', members: members.slice(2), tableName: '2' }).view;
  const update = call('board', { id: first.id, frame: '3.4@', compactMatches: true }).patch;
  expect(update.matches).toBeUndefined();
  expect(update.updatedMatch).toMatchObject({ id: first.id, liveScores: [241, 301] });
  const rows = next.matches.filter((row: { id: string }) => row.id !== first.id);
  rows.splice(update.position, 0, update.updatedMatch);
  expect(call('match', { id: first.id, base: -1 }).view.matches).toEqual(rows);
  const stale = call('undo', { id: first.id, base: -1, compactMatches: true });
  expect(stale.patch).toBeUndefined();
  expect(stale.view.matches.find((row: { id: string }) => row.id === first.id).liveScores).toEqual([
    301, 301,
  ]);
});

it('preserves stable table order on equal timestamps in compact updates', () => {
  vi.useFakeTimers({ now: new Date('2026-03-16T00:00:00.000Z') });
  try {
    const { call, members } = harness();
    const create = (ids: string[], tableName: string) =>
      call('create', { gameId: 'darts', members: ids, tableName }).view.match.id;
    const one = create(members.slice(0, 2), 'One');
    const two = create(members.slice(2), 'Two');
    for (const [id, position] of [
      [two, 1],
      [one, 0],
    ] as const) {
      const row = call('board', { id, frame: '3.4@', compactMatches: true }).patch;
      expect(row.position).toBe(position);
      expect(row.updatedMatch).toEqual(call('view').view.matches[position]);
    }
    vi.advanceTimersByTime(1);
    expect(call('undo', { id: two, compactMatches: true }).patch.position).toBe(0);
    expect(call('undo', { id: one, compactMatches: true }).patch.position).toBe(0);
  } finally {
    vi.useRealTimers();
  }
});

it('carries rematch membership through a compact score and a full refresh', () => {
  const { call, members } = harness();
  const first = call('create', { gameId: 'petanque', members: members.slice(0, 2) }).view.match;
  const score = (id: string, side: string, points: string) =>
    call('score', { id, action: 'points', values: { side, points }, compactMatches: true });
  for (const points of ['3', '3', '3', '3', '1']) score(first.id, members[0]!, points);
  const second = call('rematch', { id: first.id }).view.match;
  const update = score(second.id, members[1]!, '1').patch;
  expect(update.updatedMatch.seriesId).toBe(first.id);
  expect(update.match).toEqual(call('match', { id: second.id, base: -1 }).view.match);
  expect(update.updatedMatch).toEqual(call('view').view.matches[update.position]);
});

it('does not save a different table when the board reconnects during a handoff', () => {
  const { call, members, check } = harness();
  const open = (tableName: string, ids: string[]) =>
    call('create', { gameId: 'darts', members: ids, tableName }).view.match.id;
  const one = open('One', members.slice(0, 2));
  const two = open('Two', members.slice(2));
  const hit = call('board', { id: one, frame: 'OUT@OUT@OUT@' });
  expect(hit.patch.match.pendingOwner).toBe(members[0]);
  const ready = call('board', { id: two, frame: 'READY' });
  expect(ready.patch.match.pendingOwner).toBeUndefined();
  expect(ready.state === undefined).toBe(true);
  check(two);
  expect(call('match', { id: one }).patch.match.pendingOwner).toBe(members[0]);
  expect(call('board', { id: one, frame: 'BTN@' }).state).toBeDefined();
  check(one);
});

it('refreshes event summaries and returns full standings at the finish', () => {
  const { call, check, members } = harness();
  const competitionId = call('competition', {
    format: 'league',
    gameId: 'petanque',
    members,
    name: 'Match',
  }).savedId;
  const first = call('create', { gameId: 'petanque', competitionId, expected: 0 }).view.match;
  const id = first.id;
  const add = (points: string, compactMatches = false) =>
    call('score', {
      id,
      compactMatches,
      action: 'points',
      values: { side: first.players[0].id, points },
    });
  const scored = add('3');
  expect(scored.patch.competitions[0].played[0].summary).toContain('3');
  check(id);
  const compact = add('3', true).patch;
  expect(compact.competitions[0].played[0].summary).toContain('6');
  expect(compact.updatedMatch).toEqual(call('view').view.matches[compact.position]);
  add('3');
  add('3');
  const finished = add('1');
  expect(finished.patch).toBeUndefined();
  expect(finished.view.competitions[0].table[0].points).toBe(3);
  expect(finished.view.results).toHaveLength(1);
  check(id);
});

it('falls back to a complete view after a missed revision, language change or replacement', () => {
  const { call, members } = harness();
  const { id } = call('create', { gameId: 'qwixx', members }).view.match;
  const initial = call('match', { id });
  const favorite = call('favorite', { id: 'qwixx' });
  expect(favorite.view.games.find((g: { id: string }) => g.id === 'qwixx').favorite).toBe(true);
  const resync = call('match', { id, base: initial.base });
  expect(resync.view.games).toEqual(favorite.view.games);
  expect(call('match', { id, lang: 'en' }).view.games).not.toEqual(favorite.view.games);
  expect(call('match', { id, lang: 'en' }).patch.match.id).toBe(id);
  call('pause', { id });
  const data = call('snapshot').export;
  const replaced = call('replace', { data });
  expect(replaced.view.matches[0].status).toBe('paused');
  expect(call('match', { id }).patch.match.status).toBe('paused');
  expect(call('init', { state: replaced.state }).view.players).toHaveLength(4);
});

it('bounds UTF-8 bytes for ASCII, accented, CJK, astral and unpaired characters', () => {
  for (const text of ['', 'Darts', 'Pétanque', '一二三', '🎯', '\ud800', 'A🎲é'.repeat(100)]) {
    const limit = new TextEncoder().encode(text).length;
    expect(withinUtf8Limit(text, limit)).toBe(true);
    if (limit) expect(withinUtf8Limit(text, limit - 1)).toBe(false);
    expect(withinUtf8Limit(text, limit * 3)).toBe(true);
  }
});
