import { expect, it } from 'vitest';
import { nativeClient, openSession, addPlayers } from '../fixtures/native';
import type { Values } from '../../src/native/types';

function game(gameId: string, values: Values = {}, count?: number) {
  const call = nativeClient('fr');
  const games = call('init').view.games;
  const spec = games.find((item: { id: string }) => item.id === gameId);
  const teams = spec.teams === 'only';
  const roster = addPlayers(call, ['Ana', 'Ben', 'Cam', 'Dee']);
  const members = teams
    ? ['Blue', 'Red'].map(
        (name, i) => call('team', { name, members: roster.slice(i * 2, i * 2 + 2) }).savedId,
      )
    : roster.slice(0, count ?? spec.min);
  const { id } = call('create', { gameId, members, values, teams }).view.match;
  const view = () => call('match', { id }).view.match;
  const play = (action: string, values: Values = {}) =>
    call('score', { id, action, values }).view.match;
  const correct = (sequence: number, values: Values, ok = true) =>
    call('correct', { id, revision: view().revision, sequence, values }, ok);
  const snapshot = () => call('snapshot').export;
  return { call, id, members, view, play, correct, snapshot };
}

it('previews an older page, keeps every later score and rejects stale or superseded edits', () => {
  const { call, id, view, play, correct, snapshot } = game('molkky');
  for (let i = 0; i < 12; i++) play('score', { points: '1' });
  const { revision, entryRevision } = view();
  const older = call('history', { id, page: 1, revision }).history;
  expect(older.entries[1].correction).toMatchObject([{ id: 'points', value: '1' }]);
  expect(older.entries[2].correction).toBeUndefined();
  const before = snapshot();
  const values = { points: '5' };
  const preview = call('preview', {
    id,
    entryRevision,
    action: 'correct',
    values: { ...values, revision, sequence: '2' },
  });
  expect(preview.preview).toBe('Ana 10 · Ben 6');
  expect(preview.state).toBeUndefined();
  expect(snapshot()).toBe(before);
  const updated = correct(2, values);
  const after = snapshot();
  expect(updated.view.match.history.entries[0]).toMatchObject({ kind: 'correct', sequence: 14 });
  expect(JSON.parse(after).tables.scoreEvents.slice(0, -1)).toEqual(
    JSON.parse(before).tables.scoreEvents,
  );
  expect(
    call('history', { id, page: 1, revision: view().revision }).history.entries[2],
  ).toMatchObject({ sequence: 2, superseded: true });
  call('correct', { id, revision, sequence: 3, values }, false);
  call('correct', { id, sequence: 3, values }, false);
  correct(2, { points: '3' }, false);
  correct(14, values, false);
  correct(14, { turn: '10', points: '4' }, false);
  expect(snapshot()).toBe(after);
  const result = correct(14, { points: '6' });
  const fresh = nativeClient('fr');
  fresh('init', { state: result.state });
  expect(fresh('match', { id }).view.match.players).toMatchObject([
    { score: '11' },
    { score: '6' },
  ]);
  expect(fresh('undo', { id }).view.match.players).toMatchObject([{ score: '11' }, { score: '5' }]);
});

it('edits a whole penalty form, preserving the deck limit and one-step undo', () => {
  const { play, correct, id, call, snapshot } = game('6-qui-prend', { expansion: 'surprises' });
  play('penalties', { p0: '20', p1: '151' });
  const before = snapshot();
  correct(2, { p0: '100', p1: '72' }, false);
  expect(snapshot()).toBe(before);
  const result = correct(2, { p0: '100', p1: '71' }).view.match;
  expect(result.players).toMatchObject([{ score: '100' }, { score: '71' }]);
  expect(result.history.entries[0].correction).toMatchObject([{ value: '100' }, { value: '71' }]);
  const undone = call('undo', { id }).view.match;
  expect(undone.players).toMatchObject([{ score: '0' }, { score: '0' }]);
  expect(undone.actions[0].fields).toMatchObject([{ value: '100' }, { value: '71' }]);
});

it('recalculates later Skull King results from corrected bids and rejects impossible captures', () => {
  const { play, correct, snapshot } = game('skull-king');
  play('bids', { p0: '0', p1: '1' });
  play('result', { won: '1' });
  play('result', { won: '0' });
  play('nextRound');
  const bids = correct(3, { p0: '1', p1: '0' }).view.match;
  expect(bids.players).toMatchObject([{ score: '20' }, { score: '10' }]);
  expect(correct(4, { c14: '1' }).view.match.players[0].score).toBe('30');
  const before = snapshot();
  correct(5, { won: '1' }, false);
  correct(6, { won: '0' }, false);
  expect(snapshot()).toBe(before);
});

it('preserves the Time’s Up clock and team order when adjusting cards', () => {
  const { play, correct, view, snapshot } = game('times-up');
  play('startTimer');
  play('score', { points: '3' });
  const next = play('startTimer');
  const changed = correct(3, { points: '4' }).view.match;
  expect(changed.deadline).toBe(next.deadline);
  expect(changed.players).toMatchObject([{ score: '4' }, { active: true }]);
  expect(changed.history.entries[1].correction).toBeUndefined();
  const before = snapshot();
  correct(2, { points: '4' }, false);
  expect(snapshot()).toBe(before);
  expect(view().deadline).toEqual(next.deadline);
});

it('maintains the physical dart handoff and refuses to invalidate a subsequent leg', () => {
  const { call, id, correct, view } = game('darts');
  const current = call('board', { id, frame: '3.4@3.4@3.4@' }).view.match;
  expect(current.reaction).toBe('maximum');
  expect(current.pendingOwner).toBeTruthy();
  const changed = correct(2, { sector: '19' }).view.match;
  expect(changed.reaction).toBeUndefined();
  expect(changed.pendingOwner).toBe(current.pendingOwner);
  expect(changed.players[0].score).toBe('124');
  call('board', { id, frame: '3.4@' });
  expect(view().revision).toBe(changed.revision);
  const series = game('darts', { start: '101', legs: '2', entry: 'visit' });
  series.play('visit', { total: '101' });
  series.play('nextLeg');
  const before = series.snapshot();
  series.correct(2, { total: '90' }, false);
  expect(series.snapshot()).toBe(before);
});

it('rechecks the board lock when changing a partial visit into a bust and back', () => {
  const { call, id, correct, members } = game('darts', { start: '101' });
  const turn = call('board', { id, frame: '3.4@3.4@' }).view.match;
  expect(turn.pendingOwner).toBe(members[0]);
  const partial = correct(3, { multiplier: '1' }).view.match;
  expect(partial.reaction).toBeUndefined();
  expect(partial.pendingOwner).toBeUndefined();
  const bust = correct(4, { multiplier: '3' }).view.match;
  expect(bust.reaction).toBe('bust');
  expect(bust.pendingOwner).toBe(members[0]);
  expect(call('board', { id, frame: '3.4@' }).view.match.revision).toBe(bust.revision);
});

it('does not reopen a win over another active game or edit cancelled history', () => {
  const { call, id, play, correct, members, snapshot } = game('darts', {
    start: '101',
    entry: 'visit',
  });
  play('visit', { total: '101' });
  const other = call('create', { gameId: 'molkky', members }).view.match.id;
  const before = snapshot();
  correct(2, { total: '50' }, false);
  expect(snapshot()).toBe(before);
  call('pause', { id: other });
  const reopened = correct(2, { total: '50' }).view;
  expect(reopened.match.status).toBe('in_progress');
  expect(reopened.results).toEqual([]);
  const cancelled = call('cancel', { id }).view.match;
  expect(cancelled.history.entries[1].correction).toBeUndefined();
  correct(3, { total: '51' }, false);
});

it('allows a new semifinal score only if it preserves both finalists', () => {
  const call = openSession('fr');
  const members = addPlayers(call, ['A', 'B', 'C', 'D']);
  const gameId = 'qwixx';
  const competitionId = call('competition', {
    format: 'knockout',
    name: 'Playoffs',
    members,
    gameId,
  }).savedId;
  const play = (expected: number) =>
    call('create', { competitionId, gameId, expected }).view.match.id;
  const score = (id: string) =>
    call('score', { id, action: 'score', values: { p0_blue: '3' } }).view.match;
  const { id, revision, entryRevision } = score(play(0));
  score(play(1));
  const final = play(2);
  const before = call('snapshot').export;
  const values = { p1: '12' };
  call(
    'preview',
    {
      id,
      entryRevision,
      action: 'correct',
      values: { ...values, revision, sequence: '2' },
    },
    false,
  );
  call('correct', { id, revision, sequence: 2, values }, false);
  expect(call('snapshot').export).toBe(before);
  const corrected = call('correct', { id, revision, sequence: 2, values: { p0: '10' } });
  expect(corrected.view.competitions[0].pending).toBe(final);
});

it('replays assisted Yams from the original grid and keeps manual score choices constrained', () => {
  const { play, correct } = game('yams', { extraYamsBonus: 'true', joker: 'true' });
  play('dice', { category: '11' });
  play('dice', { category: '0' });
  expect(correct(2, { d5: '2' }).view.match.players[0].score).toBe('5');
  const manual = play('score', { category: '1', points: '4' });
  const row = manual.history.entries[0];
  expect(row.correction[0].choices.map((choice: { id: string }) => choice.id)).toEqual([
    '0',
    '2',
    '4',
    '6',
    '8',
    '10',
  ]);
  correct(row.sequence, { points: '5' }, false);
  expect(correct(row.sequence, { points: '6' }).view.match.players[0].score).toBe('11');
});

it('accepts localized Tarot halves, preserving balance and all other scores', () => {
  const { play, correct } = game('tarot');
  play('score', { cardPoints: '56', half: 'true' });
  correct(2, { p0: '52' }, false);
  const result = correct(2, { p0: '53', p1: '-26,5', p2: '-26.5' }).view.match;
  expect(result.players).toMatchObject([{ score: '53' }, { score: '-26.5' }, { score: '-26.5' }]);
});

it('keeps Scrabble rack transfers balanced and assigned to the finisher', () => {
  const { play, correct } = game('scrabble');
  play('score', { points: '6' });
  play('finish', { p1: '2' });
  correct(3, { p0: '3' }, false);
  correct(3, { p0: '-1', p1: '1' }, false);
  expect(correct(3, { p0: '3', p1: '-3' }).view.match.players).toMatchObject([
    { score: '9' },
    { score: '-3' },
  ]);
});

it.each([
  ['petanque', 'points', { points: '1' }, { points: '3' }, '3'],
  ['scrabble', 'score', { points: '8' }, { p0: '10' }, '10'],
  ['skyjo', 'score', { p0: '15', p1: '12' }, { p0: '20' }, '20'],
  ['uno', 'score', { numbers: '19' }, { points: '42' }, '42'],
  ['dominoes', 'score', { p1: '12' }, { points: '30' }, '30'],
  ['rummy', 'score', { p1: '12' }, { points: '30' }, '30'],
  ['qwixx', 'score', { p0_blue: '3' }, { p0: '10' }, '10'],
  ['clever', 'score', { p0_green: '5' }, { p0: '8' }, '8'],
  ['seven-wonders', 'score', { p0_gear: '1' }, { p0: '3' }, '3'],
  ['belote', 'score', { p0: '60', p1: '102' }, { p0: '70', p1: '92' }, '70'],
  ['flip-7', 'bust', {}, { bust: 'false', card6: 'true' }, '6'],
] as [string, string, Values, Values, string][])(
  'corrects %s and restores the adjusted journal',
  (id, action, original, edit, score) => {
    const match = game(id);
    match.play(action, original);
    const { state, view } = match.correct(2, edit);
    expect(view.match.players[0].score).toBe(score);
    const fresh = nativeClient('fr');
    fresh('init', { state });
    expect(fresh('match', { id: match.id }).view.match.players).toEqual(view.match.players);
  },
);

it('recalculates marks, chips and kept dice without overwriting later turns', () => {
  const cricket = game('cricket');
  cricket.play('dart', { sector: '20', multiplier: '3' });
  cricket.play('dart', { sector: '20', multiplier: '1' });
  expect(cricket.correct(2, { sector: '19' }).view.match.players[0]).toMatchObject({
    score: '0',
    marks: [1, 3, 0, 0, 0, 0, 0],
  });
  const dice = game('5000-10000');
  dice.play('roll', { keep0: 'true' });
  dice.play('bank');
  expect(dice.correct(2, { d1: '5' }).view.match.players[0].score).toBe('50');
  const chips = game('421');
  chips.play('roll', { d1: '4', d2: '2', d3: '1' });
  chips.play('roll', { d1: '4', d2: '3', d3: '1' });
  expect(chips.correct(2, { d1: '6', d2: '6', d3: '6' }).view.match.players[1].score).toBe('6');
});

it('recalls undone penalties after pausing and resuming', () => {
  const { id, call, play } = game('6-qui-prend');
  play('penalties', { p0: '4', p1: '3' });
  call('undo', { id });
  call('pause', { id });
  const resumed = call('resume', { id }).view.match;
  expect(resumed.actions[0].fields).toMatchObject([{ value: '4' }, { value: '3' }]);
  expect(resumed.players).toMatchObject([{ score: '0' }, { score: '0' }]);
});

it('allows changing dead jack counts and voiding a regular pétanque end', () => {
  const { play, correct } = game('petanque');
  play('dead', { p0: '1', p1: '0' });
  expect(
    correct(2, { remainingFirst: '0', remainingSecond: '2' }).view.match.players,
  ).toMatchObject([{ score: '0' }, { score: '2' }]);
  const end = play('points', { points: '3' });
  expect(
    correct(end.history.entries[0].sequence, { points: '0' }).view.match.players,
  ).toMatchObject([{ score: '0' }, { score: '2' }]);
});

it('limits corrective loot fields in three-player Skull King', () => {
  const { play, correct } = game('skull-king', { expansion: 'true', loot: 'true' }, 3);
  play('bids', { p0: '1', p1: '0', p2: '0' });
  const result = play('result', { won: '1' }).history.entries[0];
  expect(result.correction.find((f: { id: string }) => f.id === 'loot')).toMatchObject({ max: 2 });
  correct(result.sequence, { loot: '3' }, false);
});

it('returns the double card to the Flip 7 deck if a hand is corrected to a bust', () => {
  const { play, correct } = game('flip-7');
  const hand = play('hand', { card6: 'true', double: 'true', mod0: 'true' });
  expect(hand.actions[0].fields).not.toContainEqual(expect.objectContaining({ id: 'double' }));
  const bust = correct(2, { bust: 'true' }).view.match;
  expect(bust.players[0].score).toBe('0');
  expect(bust.actions[0].fields).toContainEqual(expect.objectContaining({ id: 'double' }));
  expect(bust.actions[0].fields).toContainEqual(expect.objectContaining({ id: 'mod0' }));
});

it('can reverse the resolution of tied hands in 421', () => {
  const { play, correct } = game('421');
  play('roll');
  play('roll');
  const resolved = play('resolve', { best: '0', worst: '1' });
  expect(
    correct(resolved.history.entries[0].sequence, { best: '1', worst: '0' }).view.match.players,
  ).toMatchObject([{ score: '7' }, { score: '0' }]);
});

it('replays only earlier surviving rolls when correcting a Yams turn', () => {
  const { play, correct, call, id } = game('yams', { extraYamsBonus: 'false' }, 2);
  play('dice', { category: '0' });
  play('dice', { category: '1' });
  call('undo', { id });
  const last = play('dice', { category: '1' });
  expect(
    correct(last.history.entries[0].sequence, { d1: '2', d2: '2' }).view.match.players,
  ).toMatchObject([{ score: '5' }, { score: '4' }]);
});

it('allows a blocked Scrabble game to have deductions only', () => {
  const { play, correct } = game('scrabble');
  play('score', { points: '6' });
  play('finish', { p1: '2' });
  expect(correct(3, { p0: '-1', p1: '-2' }).view.match.players).toMatchObject([
    { score: '5' },
    { score: '-2' },
  ]);
});

it('records each Punto round once and can reopen a match by correcting the winner', () => {
  const { play, correct } = game('punto');
  play('score', { winner: '1' });
  expect(play('score', { winner: '1' }).players[1]).toMatchObject({ score: '2', winner: true });
  expect(correct(2, { winner: '0' }).view.match.status).toBe('in_progress');
});

it('awards Trio immediately for the sevens, even behind, then replays an edited trio', () => {
  const { play, correct } = game('trio');
  play('score', { winner: '1' });
  play('score', { winner: '1' });
  const seven = play('score', { winner: '2', seven: 'true' });
  expect(seven.players).toMatchObject([
    { score: '0' },
    { score: '2', winner: false },
    { score: '1', winner: true },
  ]);
  expect(correct(4, { seven: 'false' }).view.match.status).toBe('in_progress');
  expect(play('score', { winner: '1' }).players[1]).toMatchObject({ score: '3', winner: true });
});

it('applies CABO calls, the special hand and one reset per player through save and reload', () => {
  const { play, call, id } = game('cabo');
  expect(play('score', { caller: '0', p0: '4', p1: '4' }).players).toMatchObject([
    { score: '0' },
    { score: '4' },
  ]);
  play('score', { caller: '0', p0: '40', p1: '0' });
  const reset = play('score', { special: '1' });
  expect(reset.players).toMatchObject([{ score: '50' }, { score: '4' }]);
  const next = nativeClient('en');
  next('init', { state: call('snapshot').export });
  const score = () => next('score', { id, action: 'score', values: { special: '1' } }).view.match;
  const second = score();
  expect(second).toMatchObject({
    status: 'in_progress',
    players: [{ score: '100' }, { score: '4' }],
  });
  expect(score()).toMatchObject({
    status: 'finished',
    players: [{ score: '150' }, { score: '4', winner: true }],
  });
});

it('breaks a CABO tie by the final hand and recalculates the reset after correction', () => {
  const { play, correct } = game('cabo');
  play('score', { p0: '90', p1: '95' });
  const total = play('score', { p0: '11', p1: '6' });
  expect(total.players).toMatchObject([
    { score: '101', winner: false },
    { score: '101', winner: true },
  ]);
  expect(correct(3, { p0: '10' }).view.match.players).toMatchObject([
    { score: '50', winner: true },
    { score: '101', winner: false },
  ]);
});

it('adds Carcassonne unfinished features and cities per field to the existing track', () => {
  const { play } = game('carcassonne');
  const end = play('score', {
    p0_track: '88',
    p0_roads: '6',
    p0_cities: '4',
    p0_monasteries: '2',
    p0_farms: '3',
    p1_track: '100',
  });
  expect(end).toMatchObject({
    status: 'finished',
    players: [{ score: '109', winner: true }, { score: '100' }],
  });
});

it('scores Ticket to Ride with penalties, completed ticket counts and longest path priority', () => {
  const { play, correct } = game('ticket-to-ride', {}, 3);
  const end = play('score', {
    p0_routes: '70',
    p0_ticketsWon: '30',
    p0_ticketsLost: '10',
    p0_longest: 'true',
    p0_completed: '2',
    p1_routes: '70',
    p1_ticketsWon: '30',
    p1_completed: '3',
    p2_ticketsLost: '8',
  });
  expect(end.players).toMatchObject([
    { score: '100', winner: false },
    { score: '100', winner: true },
    { score: '-8' },
  ]);
  expect(correct(2, { t0: '3' }).view.match.players[0].winner).toBe(true);
});

it.each([
  [
    'azul',
    { p0_track: '31', p0_columns: '1', p0_rows: '1', p0_colors: '1', p1_track: '46', p1_rows: '2' },
    '50',
    '0',
  ],
  [
    'splendor',
    {
      p0_prestige: '12',
      p0_nobles: '1',
      p0_developments: '9',
      p1_prestige: '15',
      p1_developments: '8',
    },
    '15',
    '10',
  ],
] as const)(
  'breaks final ties in %s without modifying actual scores',
  (id, values, total, changed) => {
    const { play, correct } = game(id);
    expect(play('score', values).players).toMatchObject([
      { score: total, winner: false },
      { score: total, winner: true },
    ]);
    expect(correct(2, { t1: changed }).view.match.players[0].winner).toBe(true);
  },
);

it('allows cashing out but no more rebuys once the poker table reaches its chip limit', () => {
  const { play } = game('poker', {}, 2);
  play('score', { p0: '500000000', p1: '499999999' });
  const full = play('rebuy', { buyer: '1', chips: '1' });
  expect(full.actions.map((a: { id: string }) => a.id)).toEqual(['finish']);
  const end = play('finish', { p0: '1000000000', p1: '0' });
  expect(end.players).toMatchObject([{ score: '500000000' }, { score: '-500000000' }]);
});

it('balances poker stacks with multiple rebuys and rejects unbalanced settlements atomically', () => {
  const { play, call, id, correct, snapshot } = game('poker', {}, 3);
  expect(
    play('score', { p0: '100', p1: '150', p2: '100' }).actions.map((a: { id: string }) => a.id),
  ).toEqual(['rebuy', 'finish']);
  play('rebuy', { buyer: '2', chips: '50' });
  play('rebuy', { buyer: '2', chips: '100' });
  const before = snapshot();
  call('score', { id, action: 'finish', values: { p0: '300', p1: '100', p2: '99' } }, false);
  expect(snapshot()).toBe(before);
  const end = play('finish', { p0: '300', p1: '100', p2: '100' });
  expect(end).toMatchObject({
    status: 'finished',
    players: [{ score: '200', winner: true }, { score: '-50' }, { score: '-150' }],
  });
  correct(3, { p2: '99' }, false);
  expect(correct(5, { p0: '80', p1: '320' }).view.match.players[1]).toMatchObject({
    score: '170',
    winner: true,
  });
});

it.each(['english-pool', 'american-pool'])(
  'tracks a series of %s racks and changes an earlier result',
  (id) => {
    const { play, correct } = game(id);
    play('score', { winner: '1' });
    const end = play('score', { winner: '0', end: 'true' });
    expect(end).toMatchObject({
      status: 'finished',
      players: [
        { score: '1', winner: true },
        { score: '1', winner: true },
      ],
    });
    expect(correct(2, { winner: '0' }).view.match.players[0]).toMatchObject({
      score: '2',
      winner: true,
    });
  },
);

it('keeps snooker frame scores separate from frames won, including concessions and ties', () => {
  const { play, id, call, correct } = game('snooker');
  call('score', { id, action: 'score', values: { s0: '45', s1: '45' } }, false);
  play('score', { s0: '50', s1: '25', conceded: '0' });
  const end = play('score', { s0: '28', s1: '52', end: 'true' });
  expect(end.players).toMatchObject([{ score: '0' }, { score: '2', winner: true }]);
  expect(correct(2, { conceded: '-1' }).view.match.players).toMatchObject([
    { score: '1' },
    { score: '1' },
  ]);
});

it('keeps totals hidden through previews, pauses and live scores, then restores true ranks', () => {
  const { call, id, play, view } = game('6-qui-prend', { suspense: 'true' });
  const values = { p0: '10', p1: '6' };
  expect(
    call('preview', { id, entryRevision: view().entryRevision, action: 'penalties', values })
      .preview,
  ).toBe('Totaux masqués');
  const first = play('penalties', values);
  expect(first.players.map((p: { score: string }) => p.score)).toEqual(['—', '—']);
  expect(first.lastScore).toBeUndefined();
  expect(first.audience).toBeUndefined();
  expect(first.liveScores).toBeUndefined();
  const paused = call('pause', { id }).view;
  expect(paused.matches[0].summary).toBe('Totaux masqués');
  expect(paused.matches[0].tags).toContain('Mode suspense');
  expect(paused.games.find((g: { id: string }) => g.id === '6-qui-prend').quickSettings).toContain(
    'Mode suspense',
  );
  expect(call('resume', { id }).view.match.suspense).toBe(true);
  play('nextRound');
  const final = play('penalties', { p0: '60', p1: '3' });
  expect(final.status).toBe('finished');
  expect(final.players).toMatchObject([
    { score: '70', rank: 2 },
    { score: '9', rank: 1 },
  ]);
  expect(call('rematch', { id }).view.match.suspense).toBe(true);
});

it('recalls the last effective score beyond the first history page, including corrections and undo', () => {
  const { call, id, play, correct } = game('molkky');
  play('score', { points: '4' });
  const changed = correct(2, { points: '9' }).view.match;
  const label = changed.history.entries[0].label;
  expect(changed.lastScore).toBe(label);
  play('score', { points: '3' });
  expect(call('undo', { id }).view.match.lastScore).toBe(label);
  for (let i = 0; i < 6; i++) {
    call('pause', { id });
    expect(call('resume', { id }).view.match.lastScore).toBe(label);
  }
});
