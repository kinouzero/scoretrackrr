import { expect, it, vi } from 'vitest';
import { parseBackup, validateBackup } from '#lib/storage/backup';
import { openSession, addPlayers } from '../fixtures/native';

const photo = 'data:image/jpeg;base64,QQ==';
const ids = (rows: { id: string }[]) => rows.map(({ id }) => id);

function library() {
  const call = openSession();
  addPlayers(call, ['Ana', 'Ben', 'Cam', 'Dee']);
  const members = ids(call('view').view.players);
  call('team', { name: 'Blue', members: members.slice(0, 2) });
  const teams = ids(call('team', { name: 'Red', members: members.slice(2) }).view.teams);
  const finish = (inTeams = false) => {
    const { id } = call('create', {
      gameId: 'darts',
      teams: inTeams,
      members: inTeams ? teams : members.slice(0, 2),
      values: { start: '101', entry: 'visit' },
    }).view.match;
    call('score', { id, action: 'visit', values: { total: '101' } });
    return id;
  };
  return { call, members, teams, finish };
}

it.each([
  ['profile', 'an unrelated photo', { avatarImage: photo }],
  ['profile', 'a legacy guest flag and an email', { isGuest: true, email: 'ana@example.org' }],
  ['profile', 'a non-string avatar', { avatar: ['star'] }],
  [
    'profile',
    'a malformed photo',
    { avatar: 'photo', avatarImage: 'data:image/jpeg;base64,A====' },
  ],
  ['snapshot', 'an unrelated photo', { avatarImage: photo }],
  ['team', 'a non-string avatar', { avatar: ['flag'] }],
] as const)('rejects a %s with %s before it can replace the library', (target, _issue, invalid) => {
  const { call, finish } = library();
  finish();
  const original = call('snapshot').export;
  const data = JSON.parse(original);
  const rows = {
    profile: data.tables.players,
    snapshot: data.tables.matches[0].playersSnapshot,
    team: data.tables.teams,
  };
  Object.assign(rows[target][0], invalid);
  call('replace', { data: JSON.stringify(data) }, false);
  expect(call('snapshot').export).toEqual(original);
});

it('preserves the photo source on a rename but unlinks Gravatar when the email changes or is cleared', () => {
  const {
    call,
    members: [id],
  } = library();
  const profile = { id, name: 'Ana', avatar: 'gravatar', email: 'ana@example.org', photo };
  call('player', profile);
  expect(call('player', { id, name: 'Ann' }).view.players[0]).toMatchObject({
    ...profile,
    name: 'Ann',
  });
  const changed = call('player', { id, name: 'Ann', email: 'ann@example.org' }).view.players[0];
  expect(changed.avatar).toBe('initials');
  expect(changed.photo).toBeUndefined();
  call('player', profile);
  const cleared = call('player', { id, name: 'Ann', email: '' }).view.players[0];
  expect(cleared.avatar).toBe('initials');
  expect(cleared.email).toBeUndefined();
  expect(cleared.photo).toBeUndefined();
  call('player', { id, name: 'Ann', photo });
  expect(call('player', { id, name: 'Ann', avatar: 'star' }).view.players[0].photo).toBeUndefined();
});

it('reuses older guest profiles without losing their teams or changing completed matches', () => {
  const { call, members, teams, finish } = library();
  const matchId = finish(true);
  const legacy = JSON.parse(call('snapshot').export);
  const [player] = legacy.tables.players;
  player.isGuest = true;
  for (const entry of legacy.tables.matches[0].playersSnapshot)
    entry.isGuest = entry.id === player.id;
  const restored = call('init', { state: JSON.stringify(legacy) });
  expect(restored.view.players[0]).toMatchObject({ id: members[0], name: 'Ana' });
  expect(restored.view.players[0]).not.toHaveProperty('isGuest');
  expect(restored.view.teams[0]).toMatchObject({ id: teams[0], members: members.slice(0, 2) });
  const updated = call('player', { id: player.id, name: 'Anna', email: 'anna@example.org' });
  expect(call('init', { state: updated.state }).view.players[0]).toMatchObject({
    id: player.id,
    email: 'anna@example.org',
    name: 'Anna',
  });
  expect(call('match', { id: matchId }).view.match.players[0]).toMatchObject({
    member: 'Ana',
    memberNames: ['Ana', 'Ben'],
  });
  const saved = JSON.parse(call('snapshot').export).tables;
  expect(saved.players[0]).not.toHaveProperty('isGuest');
  expect(saved.matches[0].playersSnapshot[0]).not.toHaveProperty('isGuest');
  expect(saved.matches[0].playersSnapshot[0]).not.toHaveProperty('email');
});

it('repairs obsolete memberships on upgrade and sync without changing the historical lineup', () => {
  const { call, teams, members, finish } = library();
  const id = finish(true);
  const data = JSON.parse(call('snapshot').export);
  const [blue, red] = data.tables.teams;
  blue.avatar = 'star';
  blue.format = 'petanque_doublette';
  delete blue.memberOrder;
  for (const index of [0, 2, 3]) data.tables.players[index].deletedAt = data.exportedAt;
  const raw = JSON.stringify(data);
  const recovered = call('init', { state: raw });
  const synced = call('replace', { data: raw });
  expect(synced.view.teams).toEqual(recovered.view.teams);
  expect(call('init', { state: synced.state }).view.teams).toMatchObject([
    { id: blue.id, members: [members[1]] },
  ]);
  expect(call('match', { id }).view.match.players).toMatchObject([
    { member: 'Ana', memberNames: ['Ana', 'Ben'] },
    { memberNames: ['Cam', 'Dee'] },
  ]);
  call('team', { id: teams[0], name: 'Navy', members: [members[1]] });
  const repaired = parseBackup(call('snapshot').export);
  validateBackup(repaired);
  expect(repaired.tables.teams[0]).toMatchObject({ name: 'Navy', avatar: 'star', format: 'free' });
  expect(repaired.tables.teams[1]).toMatchObject({ id: red.id, deletedAt: data.exportedAt });
  expect(call('deletePlayer', { id: members[1] }).view.teams).toEqual([]);
});

it('removes several profiles in one team revision and preserves the remaining membership and order', () => {
  const {
    call,
    teams: [id],
    members,
  } = library();
  call('team', { id, name: 'Blue', members: [members[2], members[1], members[3], members[0]] });
  const before = JSON.parse(call('snapshot').export).tables;
  const removed = call('deletePlayers', { members: members.slice(0, 2) });
  expect(call('init', { state: removed.state }).view.teams[0].members).toEqual(members.slice(2));
  const after = JSON.parse(call('snapshot').export).tables;
  expect(after.teams[0].revision).toBe(before.teams[0].revision + 1);
  expect(after.players[0].revision).toBe(before.players[0].revision + 1);
  expect(after.teamMemberships).toEqual(
    before.teamMemberships.filter((m: { playerId: string }) =>
      members.slice(2).includes(m.playerId),
    ),
  );
});

it('uses current profiles only for a new rematch and never recreates deleted participants', () => {
  const { call, members, finish } = library();
  call('player', { id: members[0], name: 'Ana', photo });
  const id = finish();
  call('player', { id: members[0], name: 'Ann', photo: '', avatar: 'sun' });
  const played = call('rematch', { id }).view.match;
  expect(played.players[0].id).toBe(members[1]);
  expect(played.players[1]).toMatchObject({ name: 'Ann', avatar: 'sun' });
  expect(played.players[1].photo).toBeUndefined();
  call('deletePlayer', { id: members[0] });
  const original = call('match', { id }).view.match;
  expect(original.players[0]).toMatchObject({ name: 'Ana', photo });
  expect(original.rematchIssue).toBeTruthy();
  call('rematch', { id }, false);
  expect(call('match', { id: played.id }).view.match.status).toBe('in_progress');
});

it('allows a reordered team to play again but requires a new match for a different lineup', () => {
  const { call, members, teams, finish } = library();
  const id = finish(true);
  const issue = () =>
    call('view').view.matches.find((row: { id: string }) => row.id === id).rematchIssue;
  expect(issue()).toBeUndefined();
  call('team', { id: teams[1], name: 'Orange', members: members.slice(2).reverse() });
  const next = call('rematch', { id }).view.match;
  expect(next.players[0]).toMatchObject({
    name: 'Orange',
    member: 'Dee',
    memberNames: ['Dee', 'Cam'],
  });
  expect(call('match', { id }).view.match.players[1].memberNames).toEqual(['Cam', 'Dee']);
  call('team', { id: teams[1], name: 'Orange', members: [members[2]] });
  expect(issue()).toBeTruthy();
  expect(call('match', { id }).view.match.rematchIssue).toBe(issue());
  call('rematch', { id }, false);
  call('team', { id: teams[1], name: 'Orange', members: members.slice(2) });
  expect(issue()).toBeUndefined();
  call('deleteTeam', { id: teams[0] });
  expect(issue()).toBeTruthy();
  call('rematch', { id }, false);
});

it('does not save a profile revision that cannot be reopened', () => {
  const {
    call,
    members: [id],
  } = library();
  const file = JSON.parse(call('snapshot').export);
  file.tables.players[0].revision = Number.MAX_SAFE_INTEGER;
  call('replace', { data: JSON.stringify(file) });
  const before = call('snapshot').export;
  call('player', { id, name: 'Ann' }, false);
  call('deletePlayer', { id }, false);
  expect(call('snapshot').export).toEqual(before);
});

it('assigns a random frame once on quick creation and preserves custom choices on edits', () => {
  const call = openSession();
  const random = vi.spyOn(Math, 'random').mockReturnValueOnce(0);
  try {
    const first = call('player', { name: 'Ana' });
    expect(first.view.players[0].color).toBe('#db3030');
    call('player', { id: first.savedId, name: 'Anna' });
    const second = call('player', { name: 'Ben', color: '#197abc' });
    const members = [first.savedId, second.savedId];
    const team = call('team', { name: 'Pair', members });
    const color = team.view.teams[0].color;
    expect(color).toMatch(/^#[a-f0-9]{6}$/);
    const edited = call('team', { id: team.savedId, name: 'Duo', members });
    expect(edited.view.teams[0].color).toBe(color);
    expect(edited.view.players.map(({ color }: { color: string }) => color).sort()).toEqual([
      '#197abc',
      '#db3030',
    ]);
  } finally {
    random.mockRestore();
  }
});
