import { expect, it } from 'vitest';
import { gameCatalog } from '#lib/domain/games/catalog';
import { gameLineup } from '#lib/domain/games/lineup';
import { openSession, addPlayers } from '../fixtures/native';
import type { detail } from '../../src/native/matches';

type Match = ReturnType<typeof detail>;
const ids = (rows: { id: string }[]) => rows.map((row) => row.id);
const active = (match: Match) => match.players.find((row) => row.active);

function teams(gameId: string, values: Record<string, string> = {}) {
  const call = openSession();
  addPlayers(call, ['Alice', 'Bert', 'Cara', 'Drew']);
  const players = ids(call('view').view.players);
  call('team', { name: 'Blue', members: players.slice(0, 2) });
  const members = ids(call('team', { name: 'Red', members: players.slice(2) }).view.teams);
  const match: Match = call('create', { gameId, teams: true, members, values }).view.match;
  const { id } = match;
  const play = (op: string, params: Record<string, unknown> = {}): Match =>
    call(op, { id, ...params }).view.match;
  const board = (frame: string) => play('board', { frame });
  return { match, play, board, call };
}

it.each(gameCatalog.filter(({ id }) => gameLineup(id).teams !== 'none'))(
  'shows both ordered team rosters on the scorer and audience boards for $id',
  ({ id }) => {
    const { match } = teams(id);
    const rosters = [
      { name: 'Blue', memberNames: ['Alice', 'Bert'] },
      { name: 'Red', memberNames: ['Cara', 'Drew'] },
    ];
    expect(match.players).toMatchObject(rosters);
    expect(match.audience?.players).toMatchObject(rosters);
    if (id === 'petanque') {
      for (const team of match.players) expect(team.member).toBeUndefined();
    }
  },
);

it.each(['darts', 'cricket'])(
  'keeps the last %s thrower on screen until the GranBoard handoff',
  (gameId) => {
    const { match, board, call, play } = teams(gameId);
    expect(active(match)?.member).toBe('Alice');
    const held = call('board', { id: match.id, frame: 'OUT@OUT@OUT@' });
    expect(held.view.match.players[0].member).toBe('Alice');
    call('init', { state: held.state });
    expect(play('match').players[0]?.member).toBe('Alice');
    expect(active(board('BTN@'))?.member).toBe('Cara');
    const waiting = board('OUT@OUT@OUT@');
    expect(waiting.players[1]?.member).toBe('Cara');
    expect(waiting.visit).toBe(1);
    expect(active(play('undo'))?.member).toBe('Cara');
    board('OUT@');
    const next = board('BTN@');
    expect(next.visit).toBe(2);
    expect(active(next)?.member).toBe('Bert');
  },
);

it('switches teammates exactly once when a leg winner also throws first next leg', () => {
  const { board, play } = teams('darts', { start: '101', legs: 'bestOf2', sets: '2' });
  const win = '3.4@3.6@2.3@';
  for (const next of ['Bert', undefined]) {
    board('OUT@OUT@OUT@');
    expect(active(board('BTN@'))?.member).toBe('Cara');
    const leg = board(win);
    expect(leg.players[1]?.member).toBe('Cara');
    expect(active(board('BTN@'))?.member).toBe('Drew');
    const set = board(win);
    expect(set.players[1]?.member).toBe('Drew');
    if (next) expect(active(board('BTN@'))?.member).toBe(next);
    else expect(set.status).toBe('finished');
  }
  expect(active(play('rematch'))).toMatchObject({ name: 'Blue', member: 'Alice' });
});

it('keeps the winning teammate on the final result and lets the loser start a rematch without cork', () => {
  const { match, play } = teams('darts', { start: '101', entry: 'visit', cork: '2' });
  expect(active(match)?.member).toBe('Cara');
  const won = play('score', { action: 'visit', values: { total: '101' } });
  expect(won.players.find((row) => row.winner)?.member).toBe('Cara');
  expect(ids(won.players)).toEqual(ids(match.players));
  expect(won.players).toMatchObject([
    { name: 'Red', rank: 1 },
    { name: 'Blue', rank: 2 },
  ]);
  const again = play('rematch');
  expect(active(again)).toMatchObject({ name: 'Blue', member: 'Alice' });
  expect(again.series?.standings).toMatchObject([
    { name: 'Red', wins: 1 },
    { name: 'Blue', wins: 0 },
  ]);
  expect(again.options).not.toContain('Cork');
});

it('counts only effective scores across leg changes, undos and corrections', () => {
  const { play } = teams('darts', { start: '101', legs: '2', entry: 'visit' });
  const visit = (total: string) => play('score', { action: 'visit', values: { total } });
  visit('101');
  play('score', { action: 'nextLeg' });
  visit('17');
  play('undo');
  const incorrect = visit('12');
  play('correct', {
    sequence: incorrect.history.entries[0]!.sequence,
    revision: incorrect.revision,
    values: { total: '0' },
  });
  const done = visit('101');
  expect(done.status).toBe('finished');
  expect(done.highlights?.entries).toBe(3);
});

it('stops naming a new Mölkky thrower once an elimination ends play', () => {
  const { play } = teams('molkky');
  const score = (points: string) => play('score', { action: 'score', values: { points } });
  score('0');
  const second = active(score('1'));
  expect(second).toMatchObject({ member: 'Bert', memberNames: ['Alice', 'Bert'] });
  expect(second?.detail).not.toContain('Bert');
  score('0');
  score('1');
  const done = score('0');
  expect(done.status).toBe('finished');
  expect(done.players.find((row) => row.winner)?.detail).not.toContain('Cara');
  expect(done.players.find((row) => row.winner)?.member).toBeUndefined();
  expect(done.players.map((row) => row.rank)).toEqual([2, 1]);
  expect(active(play('rematch'))?.member).toBe('Alice');
});

it('keeps the correct Time’s Up! clue giver across rounds and stops rotating after round three', () => {
  const { play } = teams('times-up', { cardCount: '1' });
  const start = () => play('score', { action: 'startTimer' });
  const score = () => play('score', { action: 'score', values: { points: '1' } });
  for (const name of ['Alice', 'Cara']) {
    expect(active(start())?.member).toBe(name);
    score();
  }
  expect(active(start())?.member).toBe('Bert');
  const done = score();
  expect(done.status).toBe('finished');
  expect(done.highlights?.entries).toBe(3);
  expect(done.players[1]?.detail).not.toContain('Drew');
  expect(done.players[1]?.member).toBeUndefined();
  expect(active(play('rematch'))?.member).toBe('Cara');
});
