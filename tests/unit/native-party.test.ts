import { afterEach, expect, it, vi } from 'vitest';
import { nativeClient, openSession, addPlayers } from '../fixtures/native';

function roster() {
  const call = openSession();
  const people = addPlayers(call, ['Ana', 'Bea', 'Cam', 'Dan']);
  const teams = ['Oranges', 'Blues'].map(
    (name, i) => call('team', { name, members: people.slice(2 * i, 2 * i + 2) }).savedId,
  );
  return { call, people, teams };
}

function party(n = 3, competition = false) {
  const { call, teams } = roster();
  const words = ['Star fruit', 'Weather vane', 'Kite'];
  const deck = call('partyDeck', { action: 'save', name: 'Local words', members: words }).savedId;
  const fixture = competition
    ? {
        competitionId: call('competition', {
          name: 'Friday',
          teams: true,
          members: teams,
          format: 'night',
        }).savedId,
        expected: 0,
      }
    : { teams: true, members: teams };
  const { id } = call('create', {
    gameId: 'times-up',
    ...fixture,
    values: { partyDeck: deck, cardCount: String(n), durationSeconds: '60' },
  }).view.match;
  const match = () => call('match', { id }).view.match;
  const score = (action: string, ok = true) => {
    const { party, entryRevision } = match();
    return call(
      'score',
      {
        id,
        action,
        entryRevision,
        cardRevision: party?.revision,
        values: { points: String(party?.points) },
      },
      ok,
    ).view?.match;
  };
  const card = (action: string, ok = true) => {
    const { revision, party } = match();
    return call('partyCard', { id, action, revision, cardRevision: party.revision }, ok).view
      ?.match;
  };
  return { call, words, id, deck, match, score, card };
}

afterEach(() => vi.useRealTimers());

it('replays the timer settings without copying the private deck or any cards into the event', () => {
  const { call, deck, words } = party(2, true);
  const event = call('view').view.competitions[0];
  const replay = call('competition', {
    name: 'Saturday',
    format: event.format,
    teams: event.teams,
    members: event.members,
    repeatId: event.id,
  }).view.competitions[0];
  expect(replay.next.presets).toEqual([
    { gameId: 'times-up', values: { cardCount: '2', durationSeconds: '60' } },
  ]);
  const snapshot = JSON.stringify(JSON.parse(call('snapshot').export).competitions);
  for (const secret of [deck, ...words]) expect(snapshot).not.toContain(secret);
});

it('deals the same user cards in all three rounds and carries skips into the next turn', () => {
  const { words, match, score, card, call, id } = party();
  expect(match().party.card).toBeUndefined();
  card('guess', false);
  for (let round = 0; round < 3; round++) {
    const first = score('startTimer');
    expect(first.duration).toBe(60);
    expect(first.remote.score).toBe(false);
    const second = card('skip').party.card;
    expect(second).not.toBe(first.party.card);
    const third = card('guess').party.card;
    const turn = score('score');
    expect(turn.party).toMatchObject({ points: 0, remaining: 2 });
    expect(score('startTimer').party.card).toBe(third);
    expect(card('guess').party.card).toBe(first.party.card);
    card('skip', false);
    expect(card('guess').party.remaining).toBe(0);
    card('guess', false);
    expect([first.party.card, second, third].sort()).toEqual([...words].sort());
    score('score');
  }
  expect(match().status).toBe('finished');
  expect(match().players.map((p: { score: string }) => p.score)).toEqual(['3', '6']);
  const rematch = call('rematch', { id }).view.match;
  expect(rematch.party).toMatchObject({ points: 0, remaining: 3 });
});

it('preserves local progress across pause and restart without publishing words or accepting stale gestures', () => {
  const { call, id, deck, match, score, card } = party(2, true);
  const a = score('startTimer');
  const copy = call('snapshot').export;
  const b = card('guess');
  expect(b.audience).toMatchObject({
    seconds: b.seconds,
    deadline: b.deadline,
    headline: 'Ana to play',
    highlight: '1 card remaining',
    context: 'Guessed this turn · 1',
  });
  for (const secret of [a.party.card, b.party.card, b.party.name, b.party.revision]) {
    expect(JSON.stringify(b.audience)).not.toContain(secret);
  }
  call(
    'partyCard',
    { id, revision: a.revision, action: 'guess', cardRevision: a.party.revision },
    false,
  );
  call('remote', { id, entryRevision: b.entryRevision, action: 'score', points: 1 }, false);
  call(
    'score',
    {
      id,
      entryRevision: b.entryRevision,
      cardRevision: b.party.revision,
      action: 'score',
      values: { points: '2' },
    },
    false,
  );
  expect(call('snapshot').export).toEqual(copy);
  expect(card('undo').party.card).toBe(a.party.card);
  card('guess');
  call('partyDeck', { action: 'delete', id: deck });
  const saved = call('pause', { id }).state;
  call('init', { state: saved });
  expect(call('resume', { id }).view.match.party).toMatchObject({ points: 1, remaining: 1 });
  expect(match().party.card).toBeUndefined();
  expect(score('startTimer').party.card).toBe(b.party.card);
  const backup = call('snapshot').export;
  expect(backup).not.toMatch(/Local words|Star fruit|Weather vane|Kite/);
  const fresh = nativeClient();
  expect(fresh('init', { state: backup, matchId: id }).view.match.party).toBeUndefined();
  expect(
    fresh('score', { id, action: 'score', values: { points: '1' } }).view.match.players[0].score,
  ).toBe('1');
});

it('rejects late taps and restores the card prefix after undo and corrections', () => {
  vi.useFakeTimers();
  const { call, id, score, card, match } = party();
  score('startTimer');
  card('guess');
  const after = card('guess');
  score('pauseTimer');
  card('guess', false);
  expect(score('startTimer').party.card).toBe(after.party.card);
  vi.advanceTimersByTime(60001);
  card('guess', false);
  expect(match().party.card).toBeUndefined();
  const next = score('score');
  const undone = call('undo', { id, revision: next.revision }).view.match;
  expect(undone.party).toMatchObject({ points: 2, remaining: 1 });
  card('undo');
  const corrected = score('score');
  const sequence = corrected.history.entries[0].sequence;
  expect(
    call('correct', { id, revision: corrected.revision, sequence, values: { points: '2' } }).view
      .match.party.remaining,
  ).toBe(1);
});

it('keeps physical scoring available and rejects unusable decks without changing the catalog', () => {
  const { call, teams } = roster();
  const save = (members: string[], ok = false) =>
    call('partyDeck', { action: 'save', name: 'Travel', members }, ok);
  for (const invalid of [[], [' '], ['A', ' a '], ['a'.repeat(101)]]) save(invalid);
  const deck = save(['Sample'], true).savedId;
  save(['Other']);
  const req = { gameId: 'times-up', teams: true, members: teams };
  call('create', { ...req, values: { partyDeck: deck, cardCount: '2' } }, false);
  const { id } = call('create', req).view.match;
  expect(call('score', { id, action: 'startTimer' }).view.match.party).toBeUndefined();
  expect(
    call('score', { id, action: 'score', values: { points: '4' } }).view.match.players[0].score,
  ).toBe('4');
});

it('recalculates Mölkky finish, overshoot and elimination advice for the active side', () => {
  const { call, people } = roster();
  const { id } = call('create', { gameId: 'molkky', members: people.slice(0, 3) }).view.match;
  function play(points: number) {
    return call('score', { id, action: 'score', values: { points: String(points) } }).view.match;
  }
  function round(points: number) {
    play(points);
    play(1);
    return play(2);
  }
  for (let i = 0; i < 4; i++) round(12);
  expect(call('match', { id }).view.match.hint).toContain('pin 2 alone');
  expect(round(1).hint).toContain('pin 1 on its own');
  round(0);
  expect(round(0).hint).toMatch(/eliminates.*25/);
  expect(play(0).players[0].detail).toContain('Eliminated');
  const restored = call('undo', { id, lang: 'fr' }).view.match;
  expect(restored.hint).toMatch(/élimine.*quille 1/);
  expect(play(2).players[0].score).toBe('25');
});

it('isolates two tables and retains the original draw through a timer reset and undo', () => {
  const { call, teams } = roster();
  const people = addPlayers(call, ['Eli', 'Fay', 'Gia', 'Hal']);
  const visitors = ['Green', 'Purple'].map(
    (name, i) => call('team', { name, members: people.slice(i * 2, 2 * i + 2) }).savedId,
  );
  function open(tableName: string, members: string[]) {
    const deck = call('partyDeck', {
      action: 'save',
      name: tableName,
      members: [tableName + ' rose', tableName + ' violet'],
    }).savedId;
    const { id } = call('create', {
      tableName,
      members,
      teams: true,
      gameId: 'times-up',
      values: { cardCount: '2', partyDeck: deck },
    }).view.match;
    return call('score', { action: 'startTimer', id }).view.match;
  }
  const a = open('North', teams);
  const b = open('South', visitors);
  const draw = { action: 'guess', revision: a.revision, cardRevision: a.party.revision };
  call('partyCard', { ...draw, id: b.id, revision: b.revision }, false);
  const updated = call('partyCard', { ...draw, id: a.id }).view.match;
  expect(updated.party.card).toContain('North');
  expect(updated.hint).toContain('1');
  expect(call('match', { id: b.id }).view.match.party).toEqual(b.party);
  const reset = call('score', { id: a.id, action: 'resetTimer' }).view.match;
  expect(reset.party.points).toBe(0);
  expect(call('undo', { id: a.id, revision: reset.revision }).view.match.party.points).toBe(1);
  call('partyDeck', { action: 'delete', id: call('view').view.partyDecks[0].id });
  const next = call('cancel', { id: a.id });
  expect(next.state).not.toContain('North rose');
  expect(next.state).toContain('South rose');
});

it('restores skipped cards in the same order after a score is undone and the app reopens', () => {
  const { call, id, score, card, match } = party();
  const first = score('startTimer').party.card;
  const second = card('skip').party.card;
  const third = card('guess').party.card;
  expect(card('skip').party.card).toBe(first);
  const completed = score('score');
  const restart = call('undo', { id, revision: completed.revision }).state;
  call('init', { state: restart });
  expect(match().party.points).toBe(1);
  expect(score('startTimer').party.card).toBe(first);
  expect(card('undo').party).toMatchObject({ points: 1, card: third });
  expect(card('undo').party).toMatchObject({ points: 0, card: second });
  expect(card('undo').party).toMatchObject({ points: 0, card: first, undo: false });
});

it('keeps unsaved cards when an older score correction returns an extra card to the current turn', () => {
  const { call, id, score, card } = party();
  score('startTimer');
  card('guess');
  const confirmed = score('score');
  const sequence = confirmed.history.entries[0].sequence;
  score('startTimer');
  const shown = card('guess');
  const corrected = call('correct', {
    id,
    sequence,
    revision: shown.revision,
    values: { points: '0' },
  }).view.match;
  expect(corrected.party).toMatchObject({ points: 1, remaining: 2, card: shown.party.card });
  expect(card('undo').party.points).toBe(0);
});

it('preserves a paused local draw only for a matching cloud journal', () => {
  const { call, id, score, card } = party();
  score('startTimer');
  const shown = card('guess');
  call('pause', { id });
  const checkpoint = call('snapshot').export;
  call('replace', { data: checkpoint });
  call('resume', { id });
  expect(score('startTimer').party.card).toBe(shown.party.card);
  call('pause', { id });
  const other = nativeClient();
  other('init', { state: checkpoint });
  other('resume', { id });
  other('score', { id, action: 'score', values: { points: '1' } });
  call('replace', { data: other('snapshot').export });
  const updated = call('match', { id }).view;
  expect(updated.partyDecks).toHaveLength(1);
  expect(updated.match.party).toBeUndefined();
  expect(updated.match.players[0].score).toBe('1');
});

it('rejects duplicate names and cards after Unicode and whitespace normalization', () => {
  const { call } = roster();
  const create = (name: string, members: string[], ok: boolean) =>
    call('partyDeck', { name, members, action: 'save' }, ok);
  create('New deck', ['Café', 'CAFE\u0301'], false);
  create('New deck', ['green tea', ' Green\t  tea '], false);
  create('Café du jour', ['rose', 'orange'], true);
  create('cafe\u0301   DU jour', ['yellow'], false);
  expect(call('view').view.partyDecks).toHaveLength(1);
});

it('hides the card and refuses both actions exactly at the deadline, allowing review and undo', () => {
  vi.useFakeTimers();
  const { match, score, card } = party();
  const first = score('startTimer');
  vi.setSystemTime(first.deadline - 1);
  expect(card('guess').party.card).toBeTruthy();
  vi.setSystemTime(first.deadline);
  card('guess', false);
  card('skip', false);
  expect(match().party.card).toBeUndefined();
  expect(card('undo').party).toMatchObject({ points: 0, remaining: 3 });
  expect(score('score').players[0].score).toBe('0');
});

it('reconciles an increased score without consuming guessed cards or keeping impossible passes', () => {
  const { call, id, score, card, match } = party();
  score('startTimer');
  const confirmed = score('score');
  const sequence = confirmed.history.entries[0].sequence;
  const first = score('startTimer').party.card;
  card('guess');
  const shown = card('skip');
  const correct = (points: string, ok = true) =>
    call('correct', { id, sequence, revision: shown.revision, values: { points } }, ok);
  correct('3', false);
  expect(match().party).toEqual(shown.party);
  expect(correct('1').view.match.party).toMatchObject({
    points: 1,
    remaining: 1,
    card: shown.party.card,
  });
  card('skip', false);
  expect(card('undo').party).toMatchObject({ points: 0, remaining: 2, card: first, undo: false });
});

it('restores a full turn across a round boundary and a reset, including passes', () => {
  const { call, id, score, card, match } = party();
  const first = score('startTimer').party.card;
  const second = card('skip').party.card;
  const third = card('guess').party.card;
  card('guess');
  card('guess');
  expect(score('score').party.remaining).toBe(3);
  const undo = () => call('undo', { id, revision: match().revision }).view.match;
  expect(undo().party).toMatchObject({ points: 3, remaining: 0 });
  expect(card('undo').party.points).toBe(2);
  expect(score('startTimer').party.card).toBe(first);
  expect(score('resetTimer').party).toMatchObject({ points: 0, remaining: 3, undo: false });
  expect(undo().party).toMatchObject({ points: 2, remaining: 1 });
  expect(score('startTimer').party.card).toBe(first);
  expect(card('undo').party.card).toBe(third);
  expect(card('undo').party.card).toBe(second);
  expect(card('undo').party.card).toBe(first);
});

it('preserves the final millisecond through a match pause without restarting an expired timer', () => {
  vi.useFakeTimers();
  const { call, id, score, card } = party();
  const current = score('startTimer');
  vi.setSystemTime(current.deadline - 1);
  const shown = card('guess').party.card;
  call('pause', { id });
  vi.advanceTimersByTime(120000);
  call('resume', { id });
  const resumed = score('startTimer');
  expect(resumed.party.card).toBe(shown);
  expect(resumed.deadline - Date.now()).toBe(1);
  vi.advanceTimersByTime(1);
  call('pause', { id });
  const expired = call('resume', { id }).view.match;
  expect(expired.party.card).toBeUndefined();
  score('startTimer', false);
  expect(score('score').players[0].score).toBe('1');
});

it('updates Mölkky team advice after a correction and at the exact 12-point threshold', () => {
  const { call, teams } = roster();
  const { id } = call('create', { gameId: 'molkky', members: teams, teams: true }).view.match;
  const play = (points: number) =>
    call('score', { id, action: 'score', values: { points: String(points) } }).view.match;
  for (const n of [12, 1, 12, 1, 12, 1, 0, 1]) play(n);
  const missed = play(0);
  expect(missed.hint).not.toContain('eliminates');
  const current = play(1);
  expect(current.hint).toMatch(/eliminates.*14 points/);
  const sequence = missed.history.entries[0].sequence;
  const updated = call('correct', {
    id,
    sequence,
    revision: current.revision,
    values: { points: '2' },
  }).view.match;
  expect(updated.hint).toContain('pin 12 alone');
  expect(updated.hint).not.toMatch(/eliminates|resets/);
  expect(play(12).status).toBe('finished');
});

it('returns the card from the corrected turn rather than a later team’s correct answer', () => {
  const { call, id, score, card } = party();
  const first = score('startTimer').party.card;
  card('guess');
  const confirmed = score('score');
  const sequence = confirmed.history.entries[0].sequence;
  const second = score('startTimer').party.card;
  card('guess');
  score('score');
  const active = score('startTimer');
  const corrected = call('correct', {
    id,
    sequence,
    revision: active.revision,
    values: { points: '0' },
  }).view.match;
  expect(corrected.party.card).toBe(active.party.card);
  const returned = card('guess').party.card;
  expect(returned).toBe(first);
  expect(returned).not.toBe(second);
});

it('falls back to paper if a saved card history contains impossible moves', () => {
  const { call, id } = party();
  const saved = JSON.parse(call('score', { action: 'startTimer', id }).state);
  const local = saved.preferences['scoretrackrr.party.v1'];
  local.deals[0].moves = 'ggs';
  const restored = call('init', { state: JSON.stringify(saved), matchId: id }).view;
  expect(restored.partyDecks[0].count).toBe(3);
  expect(restored.match.party).toBeUndefined();
  expect(
    call('score', { action: 'score', id, values: { points: '2' } }).view.match.players[0].score,
  ).toBe('2');
});

it('restores a 1,000-card turn with repeated passes and no duplicate answers', () => {
  const { call, teams } = roster();
  const members = Array.from({ length: 1000 }, (_, i) => 'Card ' + i);
  const deck = call('partyDeck', { action: 'save', name: 'Long game', members }).savedId;
  const { id } = call('create', {
    gameId: 'times-up',
    teams: true,
    members: teams,
    values: { partyDeck: deck, cardCount: '1000' },
  }).view.match;
  const saved = JSON.parse(call('score', { action: 'startTimer', id }).state);
  const draw = saved.preferences['scoretrackrr.party.v1'].deals[0];
  const queue = draw.words.slice();
  for (let i = 1; i < 1000; i++) {
    queue.push(queue.shift());
    queue.shift();
  }
  draw.moves = 'sg'.repeat(999);
  const current = call('init', { state: JSON.stringify(saved), matchId: id }).view.match;
  expect(current.party).toMatchObject({ points: 999, remaining: 1, card: queue[0] });
  const confirmed = call('score', {
    action: 'score',
    id,
    values: { points: '999' },
    cardRevision: current.party.revision,
  }).view.match;
  expect(confirmed.players[0].score).toBe('999');
  call('undo', { id, revision: confirmed.revision });
  const resumed = call('score', { id, action: 'startTimer' }).view.match;
  expect(resumed.party).toMatchObject({ points: 999, remaining: 1, card: queue[0] });
});

it.each([
  { moves: null },
  { moves: 's'.repeat(10001) },
  {
    orders: [
      [0, 1, 1],
      [0, 1, 2],
      [0, 1, 2],
    ],
  },
])('offers paper scoring when the local deal is damaged (case %#)', (damage) => {
  const { call, id } = party();
  const saved = JSON.parse(call('score', { action: 'startTimer', id }).state);
  Object.assign(saved.preferences['scoretrackrr.party.v1'].deals[0], damage);
  const restored = call('init', { state: JSON.stringify(saved), matchId: id }).view;
  expect(restored.match.party).toBeUndefined();
  expect(restored.partyDecks[0].count).toBe(3);
});

it('preserves answers when undoing a pause but clears them when undoing the start', () => {
  const { call, id, score, card, match } = party();
  const undo = () => call('undo', { id, revision: match().revision }).view.match.party;
  score('startTimer');
  const draft = card('guess').party;
  score('pauseTimer');
  expect(undo()).toMatchObject({ points: 1, card: draft.card });
  expect(undo()).toMatchObject({ points: 0, remaining: 3, undo: false });
  score('startTimer');
  score('resetTimer');
  expect(undo()).toMatchObject({ points: 0, remaining: 3 });
  expect(undo()).toMatchObject({ points: 0, remaining: 3, undo: false });
});

it('reconstructs the final answers on undo when nobody passed a card', () => {
  const { call, id, score, card } = party();
  score('startTimer');
  for (let i = 0; i < 3; i++) card('guess');
  const confirmed = score('score');
  const restored = call('undo', { id, revision: confirmed.revision }).view.match.party;
  expect(restored).toMatchObject({ points: 3, remaining: 0, undo: true });
  expect(card('undo').party).toMatchObject({ points: 2, remaining: 1 });
});

it('retains a legal pass when an older turn with a pass gains a point', () => {
  const { call, id, score, card } = party();
  score('startTimer');
  card('skip');
  const sequence = score('score').history.entries[0].sequence;
  score('startTimer');
  const shown = card('skip');
  expect(
    call('correct', { id, sequence, revision: shown.revision, values: { points: '1' } }).view.match
      .party,
  ).toMatchObject({ points: 0, remaining: 2, undo: true });
  expect(card('undo').party).toMatchObject({ points: 0, remaining: 2, undo: false });
});

it('corrects an old round without removing cards from the wrong position in the new round', () => {
  const { call, id, score, card } = party();
  const submit = (n: number) => {
    score('startTimer');
    for (let i = 0; i < n; i++) card('guess');
    return score('score');
  };
  const sequence = submit(2).history.entries[0].sequence;
  submit(1);
  const match = submit(1);
  expect(match.party.remaining).toBe(2);
  expect(
    call('correct', { id, sequence, revision: match.revision, values: { points: '1' } }).view.match
      .party,
  ).toMatchObject({ points: 0, remaining: 3 });
});

it('discards unsaved answers from a restored turn with no start', () => {
  const { call, id, score } = party();
  score('startTimer');
  const reset = JSON.parse(call('score', { action: 'resetTimer', id }).state);
  reset.preferences['scoretrackrr.party.v1'].deals[0].moves = 'g';
  const { revision } = call('init', { state: JSON.stringify(reset), matchId: id }).view.match;
  call('pause', { id, revision });
  call('resume', { id });
  expect(score('startTimer').party).toMatchObject({ points: 0, remaining: 3, undo: false });
});
