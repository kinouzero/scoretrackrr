import { expect, it } from 'vitest';
import { gameCatalog } from '#lib/domain/games/catalog';
import { gameLineup } from '#lib/domain/games/lineup';
import { addPlayers, openSession } from '../fixtures/native';
import type { Lang, Values } from '../../src/native/types';

function scoreboard(gameId: string, lang: Lang = 'en', values: Values = {}) {
  const call = openSession(lang);
  const { min, teams } = gameLineup(gameId);
  const teamGame = teams === 'only';
  const roster = addPlayers(call, teamGame ? min * 2 : min);
  const members = teamGame
    ? Array.from(
        { length: min },
        (_, i) =>
          call('team', { name: 'Team ' + i, members: roster.slice(2 * i, 2 * i + 2) }).savedId,
      )
    : roster;
  const initial = call('create', { gameId, teams: teamGame, members, values }).view.match;
  const send = (op: string, input = {}) => call(op, { id: initial.id, ...input }).view.match;
  return {
    initial,
    send,
    score: (action: string, values: Values = {}) => send('score', { action, values }).audience,
  };
}

it.each(gameCatalog)('projects a separate read-only scoreboard for $id', ({ id }) => {
  const { initial } = scoreboard(id);
  const board = initial.audience;
  expect(board).toMatchObject({ title: initial.name, round: initial.round });
  expect(board.players).toHaveLength(initial.players.length);
  for (const [index, player] of board.players.entries()) {
    const { id, name, score, active, memberNames } = initial.players[index];
    expect(player).toMatchObject({ id, name, score, role: active ? 'active' : 'idle' });
    if (memberNames) expect(player.memberNames).toEqual(memberNames);
    else expect(player).not.toHaveProperty('memberNames');
    expect(Object.keys(player).sort()).toEqual(expect.arrayContaining(['primary', 'secondary']));
    expect(
      Object.keys(player).every((key) =>
        [
          'id',
          'name',
          'memberNames',
          'score',
          'role',
          'primary',
          'secondary',
          'progress',
          'marks',
        ].includes(key),
      ),
    ).toBe(true);
  }
  expect(
    Object.keys(board).every((key) =>
      [
        'title',
        'round',
        'headline',
        'context',
        'highlight',
        'players',
        'deadline',
        'seconds',
      ].includes(key),
    ),
  ).toBe(true);
});

it('keeps X01 stats, the actual thrower and the checkout in sync with GranBoard', () => {
  const { send, initial } = scoreboard('darts', 'fr', { start: '101', legs: 'bestOf2', sets: '2' });
  const hit = send('board', { frame: '3.4@' });
  expect(hit.audience.context).toContain(hit.checkouts[0].join(' → '));
  expect(hit.audience.highlight).toContain('T20');
  const bust = send('board', { frame: '3.4@' }).audience;
  expect(bust.highlight).toContain('Bust');
  expect(bust.context).toContain(initial.players[1].name);
  expect(bust.players.map(({ role }: { role: string }) => role)).toEqual(['waiting', 'idle']);
  expect(bust.players[0]).toMatchObject({ score: '101', primary: '0 set · 0 leg · Moy. 0,00' });
  expect(bust.players[0].secondary).toContain('Bust');
  const next = send('board', { frame: 'BTN@' }).audience;
  expect(next.players[1].role).toBe('active');
  expect(next.highlight).not.toContain('Bust');
  expect(send('undo').audience).toEqual(hit.audience);
});

it('shows which Cricket targets closed and clears the display on pause', () => {
  const { send } = scoreboard('cricket');
  const board = send('board', { frame: '3.4@' }).audience;
  expect(board.players[0].marks).toEqual([3, 0, 0, 0, 0, 0, 0]);
  expect(send('pause')?.audience).toBeUndefined();
  expect(send('resume').audience).toEqual(board);
});

it('counts closed targets when Cricket has no points and follows the next player', () => {
  const { send, initial } = scoreboard('cricket', 'fr', { cricketPoints: 'false' });
  const turn = send('board', { frame: '3.4@' });
  expect(turn.players[0].score).toBe('0');
  expect(turn.audience.players[0].score).toBe('1/7');
  expect(turn.audience.context).toContain(initial.players[1].name);
  expect(send('undo').audience).toEqual(initial.audience);
});

it('announces all tied winners without retaining a turn prompt', () => {
  const { score } = scoreboard('qwixx', 'fr');
  const result = score('score', { p0_blue: '2', p1_blue: '2' });
  expect(result.headline).toBe('Ex æquo · P0, P1');
  expect(result.players).toMatchObject([{ role: 'winner' }, { role: 'winner' }]);
});

it('uses the right scoring direction and dealer for Skyjo', () => {
  const { score, initial } = scoreboard('skyjo');
  const board = score('score', { p0: '15', p1: '10' });
  expect(board.context).toContain(initial.players[1].name);
  expect(board.players[0].secondary).toBe('20 points behind');
  expect(board.players[1].secondary).toBe('In the lead');
});

it('shows the progress of a Yams sheet, including a scratched box and the upper bonus', () => {
  const { score } = scoreboard('yams');
  const scratch = score('score', { category: '0', points: '0' });
  expect(scratch.players[0]).toMatchObject({ progress: 1 / 13, primary: '1/13 boxes filled' });
  for (let category = 1; category < 5; category++)
    score('score', { category: String(category), points: String((category + 1) * 4) });
  const bonus = score('score', { category: '5', points: '30' });
  expect(bonus.players[0].secondary).toContain('+35');
});

it('distinguishes eliminated Mölkky players from the last player standing', () => {
  const { score } = scoreboard('molkky');
  for (let i = 0; i < 2; i++) {
    score('score', { points: '0' });
    score('score', { points: '4' });
  }
  const result = score('score', { points: '0' });
  expect(result.headline).toContain(result.players[1].name);
  expect(result.players[0].progress).toBeUndefined();
  expect(result.players[1]).toMatchObject({ role: 'winner', progress: 8 / 50, secondary: '' });
});

it('keeps Skull King bids private when moving on to tricks', () => {
  const { initial, score } = scoreboard('skull-king');
  const tricks = score('bids', { p0: '1', p1: '0' });
  expect(tricks.headline).not.toEqual(initial.audience.headline);
  for (const player of tricks.players) {
    expect(player).toMatchObject({ primary: '', secondary: '', score: '0' });
  }
});
