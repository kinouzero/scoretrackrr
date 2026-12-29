import { expect, it } from 'vitest';
import { openSession, addPlayers } from '../fixtures/native';

function round() {
  const call = openSession();
  const members = addPlayers(call, ['Alice', 'Bob']);
  const { id } = call('create', {
    gameId: 'darts',
    members,
    values: { start: '701', entry: 'visit' },
  }).view.match;
  const visit = () => call('score', { id, action: 'visit', values: { total: '10' } }).view.match;
  return { call, id, visit };
}

it('reads ten actions at a time without returning another library or writing a change', () => {
  const { call, id, visit } = round();
  for (let i = 0; i < 18; i++) visit();
  const { history, revision } = visit();
  expect(history).toMatchObject({ total: 20, pages: 2, page: 0 });
  expect(history.entries.map((row: { sequence: number }) => row.sequence)).toEqual([
    20, 19, 18, 17, 16, 15, 14, 13, 12, 11,
  ]);
  const before = call('snapshot').export;
  const result = call('history', { id, revision, page: 1 });
  expect(Object.keys(result).sort()).toEqual(['history', 'ok']);
  expect(result.history.entries).toHaveLength(10);
  expect(result.history.entries.at(-1)).toMatchObject({
    sequence: 1,
    kind: 'start',
    superseded: false,
  });
  expect(result.history.entries[0]).toMatchObject({
    sequence: 10,
    kind: 'record',
    label: expect.stringContaining('10 points'),
  });
  for (const page of [2, -1, null, 1.5, '1', Number.MAX_SAFE_INTEGER])
    call('history', { id, revision, page }, false);
  call('history', { id, page: 0 }, false);
  expect(call('snapshot').export).toEqual(before);
  const next = visit();
  expect(next.history).toMatchObject({ page: 0, pages: 3, total: 21 });
  call('history', { id, revision, page: 1 }, false);
  expect(call('history', { id, revision: next.revision, page: 2 }).history.entries).toEqual([
    result.history.entries.at(-1),
  ]);
});

it('links an undo to the original score on another page after reopening and switching languages', () => {
  const { call, id, visit } = round();
  visit();
  call('undo', { id });
  for (let i = 0; i < 9; i++) visit();
  const saved = call('snapshot').export;
  const fresh = openSession();
  const { history, revision } = fresh('init', { state: saved, matchId: id }).view.match;
  expect(history.entries.at(-1)).toMatchObject({
    sequence: 3,
    kind: 'undo',
    label: expect.stringContaining('2'),
  });
  const first = fresh('history', { id, revision, page: 0, lang: 'fr' }).history;
  expect(first.entries.at(-1).label).toContain('Action n°2 annulée');
  const earlier = fresh('history', { id, revision, page: 1, lang: 'fr' }).history;
  expect(earlier.entries[0]).toEqual({
    sequence: 2,
    kind: 'record',
    superseded: true,
    label: 'Alice : volée 10 points',
    timestamp: JSON.parse(saved).tables.scoreEvents[1].timestamp,
  });
  expect(fresh('snapshot').export).toBe(saved);
});

it('shows a bust instead of implying that a failed X01 checkout reduced the score', () => {
  const call = openSession();
  const members = addPlayers(call, ['Ada', 'Cam']);
  const { id } = call('create', {
    gameId: 'darts',
    members,
    values: { entry: 'visit', start: '101', doubleOut: 'true' },
  }).view.match;
  const first = call('score', { id, action: 'visit', values: { total: '100' } }).view.match;
  expect(first.players[0].score).toBe('101');
  expect(first.history.entries[0].label).toMatch(/100.*bust/i);
  const dart = call('create', {
    gameId: 'darts',
    members,
    values: { start: '101', doubleOut: 'true', legs: 'bestOf2' },
  }).view.match;
  const bust = call('board', { id: dart.id, frame: '3.4@3.6@' }).view.match;
  expect(bust.players[0].score).toBe('101');
  expect(bust.history.entries[0].label).toMatch(/bust/i);
  expect(bust.history.entries[1].label).not.toMatch(/bust/i);
});

it('reports the second Yams bonus and the Mölkky reset from the actual score change', () => {
  const call = openSession();
  const members = addPlayers(call, ['Ada', 'Cam']);
  const { id } = call('create', { gameId: 'yams', members }).view.match;
  const roll = (category: string) =>
    call('score', {
      id,
      action: 'dice',
      values: { category, d1: '2', d2: '2', d3: '2', d4: '2', d5: '2' },
    }).view.match;
  roll('11');
  roll('11');
  const bonus = roll('1');
  expect(bonus.players[0].score).toBe('160');
  expect(bonus.history.entries[0].label).toContain('+100');
  const pins = call('create', { gameId: 'molkky', members }).view.match;
  const toss = (points: string) =>
    call('score', { id: pins.id, action: 'score', values: { points } }).view.match;
  for (let i = 0; i < 4; i++) {
    toss('12');
    toss('1');
  }
  const reset = toss('12');
  expect(reset.players[0].score).toBe('25');
  expect(reset.history.entries[0].label).toMatch(/12.*25/);
});

it('replays the effect of a historical correction on a later retained visit', () => {
  const call = openSession();
  const members = addPlayers(call, ['Ada', 'Cam']);
  const { id } = call('create', {
    gameId: 'darts',
    members,
    values: { entry: 'visit', start: '101', doubleOut: 'true' },
  }).view.match;
  for (const total of ['10', '20', '60']) call('score', { id, action: 'visit', values: { total } });
  const backup = JSON.parse(call('snapshot').export);
  const [match] = backup.tables.matches;
  const events = backup.tables.scoreEvents;
  const original = events[1];
  events.push({
    ...original,
    id: 'correction',
    commandId: 'fix-first',
    sequence: ++match.version,
    timestamp: match.updatedAt,
    supersedesId: original.id,
    payload: {
      journalVersion: 1,
      action: {
        type: 'correct',
        targetEventId: original.id,
        replacement: { ...original.payload.action, values: { total: 40, checkout: 0 } },
      },
    },
  });
  const fresh = openSession();
  const replayed = fresh('init', { state: JSON.stringify(backup), matchId: id }).view.match;
  expect(replayed.players[0].score).toBe('61');
  const [fix, last, , old] = replayed.history.entries;
  expect(fix).toMatchObject({ kind: 'correct', label: expect.stringMatching(/#2.*40 points/) });
  expect(last.label).toMatch(/60.*Bust.*61/);
  expect(old).toMatchObject({ superseded: true, label: expect.stringContaining('10 points') });
  const restored = fresh('undo', { id, revision: replayed.revision }).view.match;
  expect(restored.history.entries[0].label).toContain('#4');
  expect(restored.players[0]).toMatchObject({ score: '61', active: true });
  const other = fresh('undo', { id, revision: restored.revision });
  expect(other.view.match.history.entries[0].label).toContain('#3');
  const reopened = openSession();
  const resumed = reopened('init', { state: other.state, matchId: id }).view.match;
  expect(resumed.players[1]).toMatchObject({ score: '101', active: true });
  const originalTurn = reopened('undo', { id, revision: resumed.revision }).view.match;
  expect(originalTurn.history.entries[0].label).toContain('#5');
  expect(originalTurn.players[0]).toMatchObject({ score: '101', active: true });
  expect(originalTurn.canUndo).toBe(false);
});
