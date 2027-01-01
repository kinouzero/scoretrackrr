import { expect, it, vi } from 'vitest';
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
    const visit = board('3.4@3.6@3.3@');
    expect(visit.turnChanged).toBeUndefined();
    const hits = visit.view.match;
    call('pause');
    reload();
    call('favorite', { id: 'molkky' });
    expect(call('resume', { id }).turnChanged).toBeUndefined();
    const waiting = reload();
    expect(waiting.pendingOwner).toBe(members[0]);
    expect(waiting.dartsThrown).toEqual(['T20', 'D20', '20']);
    expect(waiting.players).toEqual(hits.players);
    expect(waiting.checkouts).toEqual([]);
    expect(waiting.actions).toEqual([{ id: 'handoff', label: 'Next player', fields: [] }]);
    expect(board('3.4@').state).toBeUndefined();
    call('score', { action: 'dart', values: { sector: '1', multiplier: '1' } }, false);
    const handoff = board('BTN@');
    expect(handoff).toMatchObject({ turnChanged: true, sound: 'next' });
    const next = handoff.view.match;
    expect(next.history).toEqual(waiting.history);
    expect(next.players[1].active).toBe(true);
    expect(next.pendingOwner).toBeUndefined();
    expect(next.dartsThrown).toEqual([]);
    expect(reload().pendingOwner).toBeUndefined();
  },
);

it.each(['darts', 'cricket'])(
  'keeps a %s handoff through another game and a cloud update only for the same visit',
  (kind) => {
    const { call, id, members, board, reload } = game(kind);
    board('OUT@OUT@OUT@');
    call('pause');
    const other = call('create', { gameId: 'yams', members }).view.match;
    call('pause', { id: other.id });
    const remote = nativeClient();
    remote('init', { state: call('snapshot').export });
    expect(remote('resume', { id }).view.match.pendingOwner).toBeUndefined();
    remote('pause', { id });
    remote('favorite', { id: 'azul' });
    call('replace', { data: remote('snapshot').export });
    reload();
    const waiting = call('resume').view.match;
    expect(waiting.pendingOwner).toBe(members[0]);
    expect(board('3.4@').state).toBeUndefined();
    const next = board('BTN@BTN@').view.match;
    expect(next.history).toEqual(waiting.history);
    expect(next.players[1].active).toBe(true);
    expect(reload().pendingOwner).toBeUndefined();

    const frame = 'OUT@OUT@OUT@BTN@OUT@OUT@OUT@';
    const localTurn = board(frame).view.match;
    call('pause');
    remote('resume', { id });
    const remoteTurn = remote('board', { id, frame }).view.match;
    expect(localTurn.pendingOwner).toBe(members[0]);
    expect(remoteTurn.pendingOwner).toBe(localTurn.pendingOwner);
    expect(remoteTurn.draftRevision).not.toBe(localTurn.draftRevision);
    remote('pause', { id });
    call('replace', { data: remote('snapshot').export });
    reload();
    expect(call('resume').view.match.pendingOwner).toBeUndefined();
    expect(board('3.4@').sound).toBe('triple');
  },
);

it.each(['darts', 'cricket'])('keeps the %s table lock after receiving a favorite', (gameId) => {
  const { call, members } = game('yams');
  const { id } = call('create', { gameId, members, tableName: 'Board' }).view.match;
  call('board', { id, frame: 'OUT@OUT@OUT@' });
  call('pause', { id });
  const remote = nativeClient();
  remote('init', { state: call('snapshot').export });
  remote('favorite', { id: 'azul' });
  const { state } = call('replace', { data: remote('snapshot').export });
  call('init', { state });
  const waiting = call('resume', { id }).view.match;
  expect(waiting.pendingOwner).toBe(members[0]);
  expect(call('board', { id, frame: '3.4@' }).state).toBeUndefined();
  expect(call('board', { id, frame: 'BTN@' }).view.match.history).toEqual(waiting.history);
});

it('allows exactly one offline handoff without writing a score or touching the cloud revision', () => {
  const { board, call, reload } = game('darts', { start: '101' });
  const bust = board('3.4@3.4@').view.match;
  expect(bust.reaction).toBe('bust');
  expect(bust.dartsThrown).toEqual(['T20', 'T20']);
  const before = call('snapshot').export;
  const release = { action: 'handoff', entryRevision: bust.entryRevision };
  const handoff = call('score', release);
  expect(handoff.turnChanged).toBe(true);
  const next = handoff.view.match;
  expect(next.pendingOwner).toBeUndefined();
  expect(next.history).toEqual(bust.history);
  expect(next.players[1].active).toBe(true);
  expect(next.entryRevision).not.toEqual(bust.entryRevision);
  expect(next.draftRevision).toBe(bust.draftRevision);
  expect(call('score', release, false).turnChanged).toBeUndefined();
  call('score', { action: 'handoff' }, false);
  expect(reload().history).toEqual(next.history);
  expect(call('snapshot').export).toEqual(before);
  expect(board('3.3@').view.match.players[1].score).toBe('81');
});

it('recognizes a maximum from one effective X01 visit across input methods', () => {
  const { call, board } = game('darts', { entry: 'visit' });
  const triple = () =>
    call('score', { action: 'dart', values: { sector: '20', multiplier: '3' } }).view.match;
  expect(triple().reaction).toBeUndefined();
  expect(triple().reaction).toBeUndefined();
  expect(triple().reaction).toBe('maximum');
  expect(triple().reaction).toBeUndefined();
  expect(call('undo').view.match.reaction).toBeUndefined();
  expect(board('3.4@').view.match.reaction).toBeUndefined();
  expect(call('score', { action: 'visit', values: { total: '120' } }).view.match.reaction).toBe(
    'maximum',
  );
  const bust = board('3.4@3.4@3.4@').view.match;
  expect(bust.reaction).toBe('bust');
  expect(board('BTN@').view.match.draftRevision).toBe(bust.draftRevision);
  expect(board('3.4@OUT@OUT@').view.match.reaction).toBeUndefined();
});

it('uses the scored amount, not the remaining score, and prioritizes a match victory', () => {
  const { call } = game('darts', { start: '301', entry: 'visit' });
  const visit = (total: string) => call('score', { action: 'visit', values: { total } }).view.match;
  expect(visit('121').reaction).toBeUndefined();
  expect(visit('180').reaction).toBe('maximum');
  expect(visit('180')).toMatchObject({ status: 'finished', reaction: 'victory' });
});

it('treats a visit of 180 that exceeds the remaining score as a bust', () => {
  const { call } = game('darts', { start: '201', entry: 'visit' });
  const visit = (total: string) => call('score', { action: 'visit', values: { total } }).view.match;
  visit('80');
  visit('80');
  expect(visit('180').reaction).toBe('bust');
  const dart = () =>
    call('score', { action: 'dart', values: { sector: '20', multiplier: '3' } }).view.match;
  expect(dart().reaction).toBeUndefined();
  expect(dart().reaction).toBeUndefined();
  expect(dart().reaction).toBe('bust');
});

it('distinguishes a maximum at the end of a leg from a match victory', () => {
  const { call, board } = game('darts', { start: '301', legs: '2', entry: 'visit' });
  call('score', { action: 'visit', values: { total: '121' } });
  call('score', { action: 'visit', values: { total: '0' } });
  const leg = board('3.4@3.4@3.4@').view.match;
  expect(leg).toMatchObject({ reaction: 'maximum', status: 'in_progress' });
  expect(board('BTN@').view.match.reaction).toBeUndefined();
});

it('only announces a victory for a single winning side in a non-darts game', () => {
  const play = (blue: string) =>
    game('qwixx').call('score', { action: 'score', values: { p0_blue: '2', p1_blue: blue } }).view
      .match;
  expect(play('2').reaction).toBeUndefined();
  expect(play('3')).toMatchObject({ status: 'finished', reaction: 'victory' });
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

it.each([
  ['darts', '3.4@3.6@2.3@'],
  ['cricket', '3.4@6.0@1.4@BTN@OUT@OUT@OUT@BTN@10.0@11.3@3.1@BTN@OUT@OUT@OUT@BTN@4.0@8.0@'],
])('credits the first board hit to the loser starting the %s rematch', (kind, finish) => {
  const { call, board, members } = game(kind, kind === 'darts' ? { start: '101' } : {});
  const result = board(finish).view.match;
  expect(result.status).toBe('finished');
  const { id } = call('rematch').view.match;
  expect(id).not.toBe(result.id);
  call('board', { frame: '3.4@' }, false);
  call('board', { id, frame: 'READY' });
  const first = call('board', { id, frame: '3.4@' }).view.match;
  expect(first.dartsThrown).toEqual(['T20']);
  expect(first.players[0]).toMatchObject({ id: members[1], active: true });
  if (kind === 'darts') expect(first.players[0].score).toBe('41');
  else expect(first.players[0].marks).toContain(3);
  expect(call('match').view.match.history).toEqual(result.history);
});

it('restores the winning visit and next starter after undoing the start of a new leg', () => {
  const { board, call, reload } = game('darts', { start: '101', legs: 'bestOf2' });
  const won = board('3.4@3.6@2.3@').view.match;
  expect(won.reaction).toBeUndefined();
  expect(won.audience.headline).toContain('board button');
  expect(won.audience.context).toContain(won.players[1].name);
  expect(won.audience.players[0]).toMatchObject({ role: 'waiting', score: '0' });
  expect(won.audience.players[1].role).toBe('idle');
  expect(won.actions.map((a: { id: string }) => a.id)).toEqual(['nextLeg']);
  call('score', { action: 'handoff' }, false);
  expect(board('BTN@').turnChanged).toBeUndefined();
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
  expect(done.reaction).toBe('victory');
  expect(done.status).toBe('finished');
  expect(done.players[0].score).toBe('0');
  expect(call('match', { id }).view.match.history).toEqual(done.history);
});

it('rejects stray hits after winning a leg with manual entry until the next leg', () => {
  const { board, call } = game('darts', { start: '101', legs: 'bestOf2', entry: 'visit' });
  const result = call('score', { action: 'visit', values: { total: '101' } });
  expect(result.audienceSound).toBe('legWin');
  expect(result.turnChanged).toBeUndefined();
  const ended = result.view.match;
  expect(ended.audience.headline).toContain(ended.players[1].name);
  expect(ended.audience.players[0].role).toBe('waiting');
  expect(board('3.4@').view.match.history).toEqual(ended.history);
  expect(board('BTN@').view.match.players[1].active).toBe(true);
});

it('treats a spoken fifty as the inner bull and hands off a finished visit without touching cloud state', () => {
  const { board, call } = game('darts');
  const initial = call('match').view.match;
  const reply = call('remote', {
    entryRevision: initial.entryRevision,
    action: 'score',
    points: 50,
  });
  expect(reply.audienceSound).toBe('doubleBull');
  const remote = reply.view.match;
  expect(remote.players[0].score).toBe('251');
  const locked = board('3.4@3.6@').view.match;
  const backup = call('snapshot').export;
  call('preview', { action: 'dart' }, false);
  call('preview', { action: 'nextLeg' }, false);
  const next = call('remote', { entryRevision: locked.entryRevision, action: 'next' });
  expect(next.turnChanged).toBe(true);
  const handoff = next.view.match;
  expect(handoff.history).toEqual(locked.history);
  expect(handoff.players[1].active).toBe(true);
  expect(call('snapshot').export).toEqual(backup);
});

it.each(['undo', 'remote', 'reconnect', 'early button'])(
  'holds a physical bust created by a correction after %s',
  (action) => {
    const { call, board, members, reload } = game('darts', { start: '101' });
    let partial;
    if (action === 'reconnect') {
      board('3.4@3.3@');
      reload();
      partial = board('READY').view.match;
    } else {
      const turn = board(action === 'early button' ? '3.4@3.3@BTN@' : '3.4@3.3@3.3@').view.match;
      partial =
        action === 'remote'
          ? call('remote', { action: 'undo', entryRevision: turn.entryRevision }).view.match
          : call('undo').view.match;
    }
    const bust = call('correct', {
      revision: partial.revision,
      sequence: partial.dartCorrections[1].sequence,
      values: { sector: '20', multiplier: '3' },
    }).view.match;
    expect(bust.pendingOwner).toBe(members[0]);
    expect(board('3.3@').state).toBeUndefined();
    const next = board('BTN@').view.match;
    expect(next.history).toEqual(bust.history);
    expect(next.players[1].active).toBe(true);
  },
);

it.each(['two undos', 'reconnect between turns', 'reopened bust'])(
  'tracks the board through an empty visit after %s',
  (scenario) => {
    const { call, board, members, reload } = game('darts', { start: '101' });
    let partial;
    if (scenario === 'reopened bust') {
      const first = board('3.4@3.4@').view.match;
      const next = board('BTN@').view.match;
      partial = call('correct', {
        revision: next.revision,
        sequence: first.dartCorrections[1].sequence,
        values: { sector: '20', multiplier: '1' },
      }).view.match;
    } else {
      board('3.4@3.3@OUT@BTN@');
      if (scenario === 'two undos') {
        board('3.3@');
        expect(call('undo').view.match.pendingOwner).toBeUndefined();
      } else {
        reload();
        board('READY');
      }
      partial = call('undo').view.match;
    }
    const bust = call('correct', {
      revision: partial.revision,
      sequence: partial.dartCorrections[1].sequence,
      values: { sector: '20', multiplier: '3' },
    }).view.match;
    expect(bust.pendingOwner).toBe(members[0]);
    expect(board('3.3@').state).toBeUndefined();
    expect(board('BTN@').view.match.history).toEqual(bust.history);
  },
);

it('does not make a spoken handoff require a board after a manual correction', () => {
  const { call } = game('darts', { start: '101' });
  const dart = (multiplier: string) =>
    call('score', { action: 'dart', values: { sector: '20', multiplier } }).view.match;
  dart('3');
  const second = dart('1');
  call('remote', { action: 'next', entryRevision: second.entryRevision });
  const partial = call('undo').view.match;
  const corrected = call('correct', {
    revision: partial.revision,
    sequence: partial.dartCorrections[1].sequence,
    values: { sector: '20', multiplier: '3' },
  }).view.match;
  expect(corrected.pendingOwner).toBeUndefined();
  expect(dart('1').players[1].score).toBe('81');
});

it('keeps an earlier correction from taking over the opponent’s physical visit', () => {
  const { board, call, members } = game('darts');
  const previous = board('3.4@3.3@3.3@').view.match;
  board('BTN@3.4@3.3@');
  const partial = call('undo').view.match;
  const edited = call('correct', {
    revision: partial.revision,
    sequence: previous.dartCorrections[0].sequence,
    values: { sector: '19', multiplier: '3' },
  }).view.match;
  expect(edited.pendingOwner).toBeUndefined();
  expect(edited.dartsThrown).toEqual(['T20']);
  expect(board('3.3@3.3@').view.match.pendingOwner).toBe(members[1]);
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

it('keeps the handoff when a table closes and forgets it on deletion', () => {
  const { board, call, id, members } = game('darts');
  board('3.4@3.6@3.3@');
  call('pause');
  expect(JSON.parse(call('deleteMatch').state).pendingChange).toBeUndefined();
  const second = call('create', { gameId: 'darts', members, tableName: 'Board' }).view.match;
  expect(second.id).not.toBe(id);
  call('board', { id: second.id, frame: '3.4@3.6@3.3@' });
  const closed = call('closeTable', { id: second.id });
  call('init', { state: closed.state });
  expect(call('resume', { id: second.id }).view.match.pendingOwner).toBe(members[0]);
});

it('celebrates live maximums, bull triples and big finishes separately from voice reactions', () => {
  const { call, board } = game('darts', { start: '501', entry: 'visit' });
  const visit = (total: string) => call('score', { action: 'visit', values: { total } }).view.match;
  expect(visit('180').celebration).toBe('ton80');
  expect(call('undo').view.match.celebration).toBeUndefined();
  expect(board('4.0@8.0@4.0@').view.match.celebration).toBe('hatTrick');
  const other = game('darts', { start: '101', entry: 'visit' });
  expect(
    other.call('score', { action: 'visit', values: { total: '101' } }).view.match,
  ).toMatchObject({
    celebration: '101',
    reaction: 'victory',
  });
});

it('celebrates nine fresh Cricket marks, not three triples on the same number', () => {
  const { board } = game('cricket');
  const whiteHorse = board('3.4@6.0@1.4@');
  expect(whiteHorse.view.match.celebration).toBe('whiteHorse');
  expect(whiteHorse.audienceSound).toBe('maximum');
  expect(game('cricket').board('3.4@3.4@3.4@').view.match.celebration).toBeUndefined();
});

it('keeps early handoffs distinct from a simultaneous hit and ignores repeated buttons', ({
  onTestFinished,
}) => {
  vi.useFakeTimers({ toFake: ['Date'] });
  onTestFinished(() => {
    vi.useRealTimers();
  });
  const { board, call } = game('darts');
  expect(board('3.3@BTN@')).toMatchObject({ turnChanged: true, sound: 'next' });
  expect(board('BTN@').turnChanged).toBeUndefined();
  expect(call('undo').turnChanged).toBeUndefined();
  expect(board('BTN@3.6@')).toMatchObject({ turnChanged: true, audienceSound: 'double' });
  expect(board('READY').turnChanged).toBeUndefined();
  const win = game('darts', { start: '101' }).board('BTN@3.4@3.6@2.3@');
  expect(win.audienceSound).toBe('win');
  expect(win.turnChanged).toBeUndefined();
});

it.each(['darts', 'cricket'])('signals a %s handoff on the final manual or spoken dart', (kind) => {
  const { call } = game(kind);
  const dart = () => call('score', { action: 'dart', values: { sector: '20', multiplier: '1' } });
  expect(dart().turnChanged).toBeUndefined();
  const second = dart();
  expect(second.turnChanged).toBeUndefined();
  const entryRevision = second.view.match.entryRevision;
  const spoken = call('remote', { action: 'score', points: 0, entryRevision });
  expect(spoken).toMatchObject({ turnChanged: true, audienceSound: 'miss' });
  expect(call('undo').turnChanged).toBeUndefined();
  expect(dart().turnChanged).toBe(true);
});

it('reacts once per physical throw without treating a handoff or a discarded hit as a miss', () => {
  const { board, call } = game('darts', { start: '501' });
  expect(board('READY').audienceSound).toBeUndefined();
  expect(board('3.3@').audienceSound).toBe('single');
  expect(board('3.6@').audienceSound).toBe('double');
  expect(board('3.4@')).toMatchObject({ sound: 'triple', audienceSound: 'high' });
  expect(board('OUT@').audienceSound).toBeUndefined();
  expect(board('BTN@').audienceSound).toBeUndefined();
  expect(board('8.0@').audienceSound).toBe('bull');
  expect(board('4.0@').audienceSound).toBe('doubleBull');
  expect(board('OUT@').audienceSound).toBe('miss');
  expect(call('undo').audienceSound).toBeUndefined();
  expect(call('match').audienceSound).toBeUndefined();
  expect(game('darts').board('BTN@').audienceSound).toBeUndefined();
});

it('uses the completed visit for the crowd, with busts and wins taking priority', () => {
  const { call, board } = game('darts', { start: '501', entry: 'visit' });
  const visit = (total: string) => call('score', { action: 'visit', values: { total } });
  expect(visit('0')).toMatchObject({ turnChanged: true, audienceSound: 'miss' });
  expect(visit('50').audienceSound).toBe('single');
  expect(visit('99').audienceSound).toBe('single');
  expect(visit('100').audienceSound).toBe('high');
  expect(visit('180').audienceSound).toBe('maximum');
  expect(board('3.4@').audienceSound).toBe('triple');
  expect(visit('40').audienceSound).toBe('high');
  expect(game('darts', { start: '101' }).board('3.4@4.0@').audienceSound).toBe('bust');
  expect(game('darts', { start: '101' }).board('3.4@3.6@2.3@').audienceSound).toBe('win');
  expect(game('darts').board('3.4@3.4@3.4@')).toMatchObject({
    sound: 'triple',
    audienceSound: 'maximum',
  });
});

it.each(['darts', 'cricket'])('keeps %s throw edits in slot order across history pages', (kind) => {
  const { call, board, reload } = game(kind);
  let match = board('3.4@3.6@3.3@').view.match;
  const [first, middle, last] = match.dartCorrections;
  expect(middle.correction).toMatchObject([
    { id: 'sector', value: '20' },
    { id: 'multiplier', value: '2' },
  ]);
  for (let i = 0; i < 11; i++) {
    match = call('correct', {
      revision: match.revision,
      sequence: match.dartCorrections[1].sequence,
      values: { sector: i % 2 === 0 ? '19' : '18', multiplier: '2' },
    }).view.match;
  }
  expect(reload().dartCorrections).toEqual([first, match.history.entries[0], last]);
  expect(match.dartsThrown).toEqual(['T20', 'D19', '20']);
  expect(board('BTN@').view.match.dartCorrections).toBeUndefined();
});
