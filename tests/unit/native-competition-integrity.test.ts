import { expect, it } from 'vitest';
import { openSession, addPlayers } from '../fixtures/native';

function library() {
  const call = openSession();
  const snapshot = () => call('snapshot').export;
  const reject = (op: string, input: Record<string, unknown> = {}) => {
    const before = snapshot();
    const reply = call(op, { lang: 'fr', ...input }, false);
    expect(snapshot()).toBe(before);
    return reply.error;
  };
  const players = (size: number) => addPlayers(call, size);
  const teams = (sizes: number[]) => {
    const ids = players(sizes.reduce((a, b) => a + b, 0));
    return sizes.map((n, i) => {
      const members = ids.splice(0, n);
      const name = 'T' + i;
      const id: string = call('team', { name, members }).savedId;
      return { id, name, members };
    });
  };
  return { call, snapshot, reject, players, teams };
}

it('rejects cloud fixtures with the wrong mode, a three-player minimum or a deleted entrant', () => {
  const { call, players, snapshot, reject } = library();
  call('competition', { members: players(4), format: 'league', gameId: 'qwixx', name: 'Friday' });
  for (const gameId of ['times-up', 'flip-7']) {
    const backup = JSON.parse(snapshot());
    backup.competitions[0].gameId = gameId;
    reject('replace', { data: JSON.stringify(backup) });
  }
  const backup = JSON.parse(snapshot());
  backup.tables.players[0].deletedAt = backup.exportedAt;
  reject('inspect', { data: JSON.stringify(backup) });
  reject('replace', { data: JSON.stringify(backup) });
});

it('checks every team in a competition and limits the players in a match, not the whole bracket', () => {
  const { teams, reject, call } = library();
  const members = teams([2, 2, 2, 2, 2, 2, 2, 1, 7, 6]).map((t) => t.id);
  const options = { name: 'Duel', format: 'league', teams: true };
  for (const gameId of ['belote', 'times-up']) {
    expect(reject('competition', { ...options, gameId, members: members.slice(0, 8) })).toContain(
      'équipes',
    );
    const event = call('competition', { ...options, gameId, members: members.slice(0, 7) });
    expect(event.view.competitions[0].next.games).toEqual([gameId]);
  }
  reject('competition', {
    ...options,
    gameId: 'times-up',
    members: [members[0], members[8], members[9]],
  });
  const night = call('competition', { ...options, format: 'night', members: members.slice(6, 8) });
  expect(night.view.competitions[0].next.games).not.toContain('times-up');
  expect(night.view.competitions[0].next.games).not.toContain('belote');
  expect(night.view.competitions[0].next.games).toContain('darts');
});

it('refuses incompatible edits and multi-player deletions, including while a fixture is paused', () => {
  const { call, teams, reject } = library();
  const [a, b] = teams([2, 2]) as [
    ReturnType<typeof teams>[number],
    ReturnType<typeof teams>[number],
  ];
  const gameId = 'belote';
  const event = call('competition', {
    name: 'Club',
    format: 'league',
    gameId,
    teams: true,
    members: [a.id, b.id],
  });
  const fixture = call('create', { competitionId: event.savedId, expected: 0, gameId }).view.match;
  call('pause', { id: fixture.id });
  expect(reject('deleteTeam', { id: b.id })).toContain('compétition');
  reject('deletePlayer', { id: a.members[0] });
  reject('deletePlayers', { members: [a.members[1], b.members[0]] });
  reject('team', { ...a, members: [a.members[0]] });
  reject('team', { ...a, members: [a.members[0], b.members[0]] });
  call('team', { ...a, name: 'Renamed', members: [...a.members].reverse() });
  call('resume', { id: fixture.id });
  call('cancel', { id: fixture.id });
  reject('deleteTeam', { id: b.id });
  call('deleteCompetition', { id: event.savedId });
  call('deleteTeam', { id: b.id });
});

it('retains the only result of a closed night and the snapshots of deleted players', () => {
  const { call, players, snapshot, reject } = library();
  const members = players(2);
  const id = call('competition', { members, name: 'Duo', format: 'night' }).savedId;
  expect(reject('deletePlayer', { id: members[1] })).toContain('compétition');
  const empty = JSON.parse(snapshot());
  empty.competitions[0].closed = true;
  reject('replace', { data: JSON.stringify(empty) });
  const match = call('create', { competitionId: id, expected: 0, gameId: 'qwixx' }).view.match;
  call('score', { id: match.id, action: 'score', values: { p0_blue: '4' } });
  const closed = call('finishNight', { id }).view.competitions[0];
  expect(reject('deleteMatch', { id: match.id })).toContain('soirée');
  call('deletePlayer', { id: members[0] });
  const restored = library().call('replace', { data: snapshot() });
  expect(restored.view.competitions[0]).toEqual(closed);
  call('deleteCompetition', { id });
  call('deleteMatch', { id: match.id });
});

it('does not reopen a completed bracket if a player needed for the final is gone', () => {
  const { call, players, reject } = library();
  const members = players(2);
  const gameId = 'qwixx';
  const event = call('competition', { members, gameId, format: 'knockout', name: 'Duo' });
  const match = call('create', { competitionId: event.savedId, expected: 0, gameId }).view.match;
  call('score', { id: match.id, action: 'score', values: { p0_blue: '3' } });
  call('deletePlayer', { id: members[0] });
  expect(reject('deleteMatch', { id: match.id })).toContain('compétition');
  call('deleteCompetition', { id: event.savedId });
  call('deleteMatch', { id: match.id });
});
