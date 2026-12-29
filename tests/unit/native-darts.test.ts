import { expect, it } from 'vitest';
import { nativeClient } from '../fixtures/native';

function game(gameId: string, values: Record<string, string> = {}) {
  let session = nativeClient();
  let id = '';
  let state: string;
  function call(op: string, args: Record<string, unknown> = {}, ok = true) {
    const reply = session(op, { id, ...args }, ok);
    if (reply.state) state = reply.state;
    return reply;
  }
  call('init');
  call('player', { name: 'Ana' });
  const members: string[] = call('player', { name: 'Ben' }).view.players.map(
    (p: { id: string }) => p.id,
  );
  id = call('create', { gameId, members, values }).view.match.id;
  const board = (frame: string) => call('board', { frame });
  const reload = () => {
    session = nativeClient();
    return call('init', { state, matchId: id }).view.match;
  };
  return { call, id, board, reload, members };
}

it.each(['darts', 'cricket'])(
  'keeps a completed %s visit until handoff, even across a pause and restart',
  (kind) => {
    const { call, board, reload, id, members } = game(kind);
    const hits = board('3.4@3.6@3.3@').view.match;
    call('pause');
    reload();
    call('favorite', { id: 'molkky' });
    call('resume', { id });
    const waiting = reload();
    expect(waiting.pendingOwner).toBe(members[0]);
    expect(waiting.dartsThrown).toEqual(['T20', 'D20', '20']);
    expect(waiting.players).toEqual(hits.players);
    expect(waiting.checkouts).toEqual([]);
    expect(waiting.actions).toEqual([{ id: 'handoff', label: 'Next player', fields: [] }]);
    expect(board('3.4@').state).toBeUndefined();
    call('score', { action: 'dart', values: { sector: '1', multiplier: '1' } }, false);
    const next = board('BTN@').view.match;
    expect(next.history).toEqual(waiting.history);
    expect(next.players[1].active).toBe(true);
    expect(next.pendingOwner).toBeUndefined();
    expect(next.dartsThrown).toEqual([]);
    expect(reload().pendingOwner).toBeUndefined();
  },
);

it('allows exactly one offline handoff without writing a score or touching the cloud revision', () => {
  const { board, call, reload } = game('darts', { start: '101' });
  const bust = board('3.4@3.4@').view.match;
  expect(bust.dartsThrown).toEqual(['T20', 'T20']);
  const before = call('snapshot').export;
  const release = { action: 'handoff', entryRevision: bust.entryRevision };
  const next = call('score', release).view.match;
  expect(next.pendingOwner).toBeUndefined();
  expect(next.history).toEqual(bust.history);
  expect(next.players[1].active).toBe(true);
  expect(next.entryRevision).not.toEqual(bust.entryRevision);
  call('score', release, false);
  call('score', { action: 'handoff' }, false);
  expect(reload().history).toEqual(next.history);
  expect(call('snapshot').export).toEqual(before);
  expect(board('3.3@').view.match.players[1].score).toBe('81');
});

it.each(['darts', 'cricket'])(
  'undoes only the misses added by one early %s button press',
  (kind) => {
    const { board, call, reload, members } = game(kind);
    const one = board('3.4@').view.match;
    const turn = board('BTN@').view.match;
    expect(turn.players[1].active).toBe(true);
    reload();
    const undone = call('undo');
    expect(undone.view.match.dartsThrown).toEqual(one.dartsThrown);
    expect(undone.view.match.players).toEqual(one.players);
    expect(undone.boardWrites).toEqual(board('READY').boardWrites);
    expect(undone.boardWrites[0]).toHaveLength(20);
    expect(reload().dartsThrown).toEqual(['T20']);
    const held = board('OUT@OUT@').view.match;
    expect(held.pendingOwner).toBe(members[0]);
    expect(call('undo').view.match.dartsThrown).toEqual(['T20', '0']);
    expect(board('3.4@').view.match.pendingOwner).toBe(members[0]);
  },
);

it('restores all three darts when an accidental button press skipped an empty visit', () => {
  const { call, board, reload } = game('darts');
  board('BTN@BTN@');
  reload();
  const match = call('undo').view.match;
  expect(match.players[0]).toMatchObject({ active: true, visitCount: 0 });
  expect(match.canUndo).toBe(false);
  expect(match.dartsThrown).toEqual([]);
});

it('drops a stale handoff marker instead of blocking another player after a restart', () => {
  const { call, id, board, members } = game('darts');
  board('3.4@OUT@OUT@BTN@');
  const { state } = board('3.3@3.3@3.3@');
  const file = JSON.parse(state);
  file.pendingChange.owner = members[0];
  const restored = call('init', { state: JSON.stringify(file), matchId: id });
  expect(restored.view.match.pendingOwner).toBeUndefined();
  expect(board('3.3@').view.match.players[0].score).toBe('221');
});

it('keeps only committed darts when a preview, rejected frame and correction reuse a turn', () => {
  const { call, board, reload } = game('darts');
  call('preview', { action: 'dart', values: { sector: '20', multiplier: '3' } });
  call('board', { frame: 'OUT@'.repeat(65) }, false);
  board('2.3@3.4@');
  call('undo');
  board('3.3@');
  const next = reload();
  expect(next.players[0].score).toBe('280');
  expect(next.dartsThrown).toEqual(['1', '20']);
  expect(next.history.entries).toHaveLength(5);
  expect(next.history.entries.at(-2).label).toContain('1 point)');
});

it.each([
  ['darts', '8.0@8.0@', '8.0@'],
  ['cricket', '3.4@6.0@', '1.4@'],
])('restores %s visit effects after an undo, a restart or switching input', (kind, first, last) => {
  const direct = game(kind);
  direct.board(first);
  const expected = direct.board(last);
  expect(expected.boardWrites.length).toBeGreaterThan(30);
  const { call, board, reload } = game(kind);
  board(first);
  reload();
  expect(board(last).boardWrites).toEqual(expected.boardWrites);
  call('undo');
  expect(board(last).boardWrites).toEqual(expected.boardWrites);
  const mixed = game(kind);
  mixed.call('score', {
    action: 'dart',
    values: { sector: kind === 'darts' ? '25' : '20', multiplier: kind === 'darts' ? '1' : '3' },
  });
  mixed.board(first.slice(first.indexOf('@') + 1));
  expect(mixed.board(last).boardWrites).toEqual(expected.boardWrites);
});

it('restores the winning visit and next starter after undoing the start of a new leg', () => {
  const { board, call, reload } = game('darts', { start: '101', legs: 'bestOf2' });
  const won = board('3.4@3.6@2.3@').view.match;
  expect(won.audience.headline).toContain('board button');
  expect(won.audience.context).toContain(won.players[1].name);
  expect(won.audience.players[0]).toMatchObject({ role: 'waiting', score: '0' });
  expect(won.audience.players[1].role).toBe('idle');
  expect(won.actions.map((a: { id: string }) => a.id)).toEqual(['nextLeg']);
  call('score', { action: 'handoff' }, false);
  board('BTN@');
  const corrected = call('undo').view.match;
  expect(corrected.lastThrower).toBe(corrected.players[0].id);
  expect(corrected.visit).toBe(1);
  expect(corrected.dartsThrown).toEqual(['T20', 'D20', '1']);
  expect(corrected.players[1].active).toBe(true);
  expect(reload().visit).toBe(1);
  expect(board('BTN@').view.match.players[1].active).toBe(true);
  expect(board('3.4@').view.match.players[1].score).toBe('41');
});

it('ignores unknown BLE messages, discarded fragments and trailing darts after a finish', () => {
  const { board, call, id } = game('darts', { start: '101' });
  expect(call('diagnose', { frame: 'NOPE@' })).toMatchObject({
    hits: [],
    boardWrites: [],
    button: false,
  });
  for (const frame of ['NOPE@', 'fragment'])
    expect(board(frame)).toMatchObject({ boardWrites: [] });
  const done = board('3.4@3.6@2.3@3.4@BTN@').view.match;
  expect(done.status).toBe('finished');
  expect(done.players[0].score).toBe('0');
  expect(call('match', { id }).view.match.history).toEqual(done.history);
});

it('rejects stray hits after winning a leg with manual entry until the next leg', () => {
  const { board, call } = game('darts', { start: '101', legs: 'bestOf2', entry: 'visit' });
  const ended = call('score', { action: 'visit', values: { total: '101' } }).view.match;
  expect(ended.audience.headline).toContain(ended.players[1].name);
  expect(ended.audience.players[0].role).toBe('waiting');
  expect(board('3.4@').view.match.history).toEqual(ended.history);
  expect(board('BTN@').view.match.players[1].active).toBe(true);
});

it('treats a spoken fifty as the inner bull and hands off a finished visit without touching cloud state', () => {
  const { board, call } = game('darts');
  const initial = call('match').view.match;
  const remote = call('remote', {
    entryRevision: initial.entryRevision,
    action: 'score',
    points: 50,
  }).view.match;
  expect(remote.players[0].score).toBe('251');
  const locked = board('3.4@3.6@').view.match;
  const backup = call('snapshot').export;
  call('preview', { action: 'dart' }, false);
  call('preview', { action: 'nextLeg' }, false);
  const handoff = call('remote', { entryRevision: locked.entryRevision, action: 'next' }).view
    .match;
  expect(handoff.history).toEqual(locked.history);
  expect(handoff.players[1].active).toBe(true);
  expect(call('snapshot').export).toEqual(backup);
});

it('ends a match by correcting the final dart without lighting the next turn', () => {
  const { board, call } = game('darts', { start: '101' });
  const { revision, history } = board('3.4@3.6@OUT@').view.match;
  const result = call('correct', {
    revision,
    sequence: history.entries[0].sequence,
    values: { sector: '1', multiplier: '1' },
  });
  expect(result.view.match.status).toBe('finished');
  expect(result.boardWrites ?? []).toEqual([]);
});

it('forgets pending darts when a table is closed or its match is deleted', () => {
  const { board, call, id, members } = game('darts');
  board('3.4@3.6@3.3@');
  call('pause');
  expect(JSON.parse(call('deleteMatch').state).pendingChange).toBeUndefined();
  const second = call('create', { gameId: 'darts', members, tableName: 'Board' }).view.match;
  expect(second.id).not.toBe(id);
  call('board', { id: second.id, frame: '3.4@3.6@3.3@' });
  const closed = call('closeTable', { id: second.id });
  expect(JSON.parse(closed.state).pendingChange).toBeUndefined();
});
