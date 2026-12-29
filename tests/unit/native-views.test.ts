import { expect, it } from 'vitest';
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
  const add = (points: string) =>
    call('score', { id, action: 'points', values: { side: first.players[0].id, points } });
  const scored = add('3');
  expect(scored.patch.competitions[0].played[0].summary).toContain('3');
  check(id);
  for (const n of [3, 3, 3]) add(String(n));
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
