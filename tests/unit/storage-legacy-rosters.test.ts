import { openDatabase } from '../fixtures/database';
import { describe, expect, it } from 'vitest';
import { petanqueVersion } from '#lib/domain/games/petanque';
import { timesUpVersion } from '#lib/domain/games/times-up';
import { DeclarativeRepository } from '#lib/storage/declarative';
import { PetanqueRepository } from '#lib/storage/petanque';
import { presetParticipants } from '#lib/storage/preset-participants';
import { createRematch } from '#lib/storage/rematch';
import { LocalRepository } from '#lib/storage/repository';
import { TeamRepository } from '#lib/storage/teams';
import {
  finishJournal,
  seedCatalog,
  seedJournal,
  startGame,
  timestamp,
  type LocalDatabase,
} from '../fixtures/journal';

const lineup = {
  mode: 'teams' as const,
  organizerPlayerId: 'alice',
  createdAt: timestamp,
  playerIds: [],
  teams: [
    { id: 'blue', revision: 0 },
    { id: 'red', revision: 0 },
  ],
};
const petanque = {
  ...lineup,
  id: 'petanque',
  target: 13 as const,
  firstThrowOwnerId: 'red',
  boulesPerPlayer: 3 as const,
};

async function legacyTeams(db: LocalDatabase) {
  const catalog = await seedCatalog(db);
  for (const id of ['blue', 'red']) {
    await db.teams.update(id, {
      revision: undefined,
      memberOrder: undefined,
      avatar: undefined,
      format: undefined,
    });
  }
  return catalog;
}

describe('legacy rosters without ordered members or revisions', () => {
  it('recovers a stable order for saved setups and rejects empty or oversized rosters', async () => {
    const db = openDatabase();
    await legacyTeams(db);
    const { rosters } = await presetParticipants(db, [], ['red', 'blue']);
    expect(rosters.map((team) => team.members.map((p) => p.id))).toEqual([
      ['emma', 'hugo'],
      ['alice', 'lucas'],
    ]);
    await db.teamMemberships.where('teamId').equals('red').modify({ leftAt: timestamp });
    await expect(presetParticipants(db, [], ['red'])).rejects.toThrow('missing_reference');
    await expect(
      presetParticipants(
        db,
        [],
        Array.from({ length: 17 }, (_, i) => 'id-' + i),
      ),
    ).rejects.toThrow('invalid_record');
  });
  it('pins the selected Time’s Up! deck and clock, rejecting stale teams without publishing extra rules', async () => {
    const db = openDatabase();
    const catalog = await legacyTeams(db);
    const games = new DeclarativeRepository(db);
    const request = {
      ...lineup,
      id: 'timer',
      versionId: timesUpVersion(timestamp).id,
      cooperativeName: '',
      timesUpOptions: { cardCount: 12, durationSeconds: 48 },
    };
    const count = await db.gameVersions.count();
    await expect(
      games.create({ ...request, teams: [lineup.teams[0]!, { id: 'red', revision: 1 }] }),
    ).rejects.toThrow('conflict');
    expect(await db.gameVersions.count()).toBe(count);
    const game = await games.create(request);
    expect(game.rulesSnapshot.definition).toMatchObject(request.timesUpOptions);
    const setup = await catalog.readSetupVersions(game.gameVersionId);
    expect(setup.versions).toContainEqual(timesUpVersion(timestamp));
    expect(setup.selected).toEqual(game.rulesSnapshot);
    expect(game.playersSnapshot.map((player) => player.id)).toEqual([
      'alice',
      'lucas',
      'emma',
      'hugo',
    ]);
  });
  it('refuses mismatched stored pétanque rules before creating a match', async () => {
    const db = openDatabase();
    await legacyTeams(db);
    const version = petanqueVersion(13, timestamp, 'teams');
    await db.gameVersions.update(version.id, { definition: { ...version.definition, target: 11 } });
    await expect(new PetanqueRepository(db).create(petanque)).rejects.toThrow('conflict');
    expect(await db.matches.get(petanque.id)).toBeUndefined();
  });
  it('keeps unchanged teams and recreates the original lineup for renamed teams in a pétanque rematch', async () => {
    const db = openDatabase();
    await legacyTeams(db);
    const games = new PetanqueRepository(db);
    const match = await games.create(petanque);
    await db.matches.update(match.id, {
      teamsSnapshot: match.teamsSnapshot.map((team) => ({
        ...team,
        format: undefined,
        avatar: undefined,
      })),
    });
    const { submit } = await startGame(db, match.id);
    await submit({ type: 'cancel' });
    await db.teams.update('red', { name: 'New name' });
    const replay = await games.rematch(match.id, {
      id: 'again',
      createdAt: timestamp,
      expectedVersion: 2,
    });
    expect(replay.teamsSnapshot.map((t) => t.id)).toEqual(['blue', 'again-team-1']);
    expect(replay.settingsSnapshot.firstThrowOwnerId).toBe('again-team-1');
    expect(replay.teamsSnapshot[1]).toMatchObject({
      name: 'red',
      format: 'free',
      playerIds: ['emma', 'hugo'],
    });
  });
  it('reuses unchanged snapshots and omits teams that never scored in the original match', async () => {
    const db = openDatabase();
    await legacyTeams(db);
    const journal = await finishJournal(db, 'original', 'phone');
    const { match } = await journal.inspect('match');
    const original = match.teamsSnapshot.map((team) => ({
      ...team,
      format: undefined,
      avatar: undefined,
    }));
    await db.matches.update(match.id, {
      settingsSnapshot: { engineConfig: { mode: 'teams', ownerIds: ['blue', 'red'] } },
      teamsSnapshot: [...original, { ...original[0]!, id: 'unused' }],
    });
    await db.teams.update('red', { name: 'New name' });
    const rematch = await createRematch(db, {
      sourceId: 'match',
      id: 'again',
      actorPlayerId: 'alice',
      deviceId: 'phone',
      expectedVersion: 4,
      createdAt: timestamp,
    });
    expect(rematch.teamsSnapshot.map((t) => t.id)).toEqual(['again-team-1', 'blue']);
    expect(rematch.teamsSnapshot[0]).toMatchObject({
      name: 'red',
      format: 'free',
      playerIds: ['emma', 'hugo'],
    });
    expect((await db.teams.get('red'))?.name).toBe('New name');
  });
  it('treats a missing revision as zero for deletion and invalidates affected teams', async () => {
    const db = openDatabase();
    await legacyTeams(db);
    await db.players.update('alice', { revision: undefined });
    await new LocalRepository(db).deletePlayer('alice', 0, timestamp);
    expect(await db.players.get('alice')).toMatchObject({ revision: 1, deletedAt: timestamp });
    expect((await db.teams.get('blue'))?.revision).toBe(1);
    await new TeamRepository(db).deleteTeam('red', 0, timestamp);
    expect(await db.teams.get('red')).toMatchObject({ revision: 1, deletedAt: timestamp });
  });
  it('keeps the previous projection when a legacy write names an unknown winner', async () => {
    const db = openDatabase();
    await seedJournal(db);
    const store = new LocalRepository(db);
    const write = (winnerId: string) =>
      store.appendScoreEvent({
        matchId: 'match',
        id: 'score',
        commandId: 'command',
        payload: {},
        actorPlayerId: 'alice',
        timestamp,
        expectedVersion: 0,
        projection: { winnerId, status: 'finished', totals: { blue: 13, red: 7 } },
      });
    await expect(write('unknown')).rejects.toThrow('invalid_record');
    expect((await db.matchProjections.get('match'))?.status).toBe('draft');
    await write('blue');
    expect((await db.matchProjections.get('match'))?.winnerId).toBe('blue');
  });
});
