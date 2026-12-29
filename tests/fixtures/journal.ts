import type { JournalAction } from '../../src/lib/domain/journal';
import type { JsonObject } from '../../src/lib/domain/records';
import { CatalogRepository } from '../../src/lib/storage/catalog';
import { LocalDatabase } from '../../src/lib/storage/database';
import { DeclarativeRepository } from '../../src/lib/storage/declarative';
import { MatchJournal } from '../../src/lib/storage/journal';
import { LocalRepository } from '../../src/lib/storage/repository';
export { LocalDatabase, MatchJournal };

export const timestamp = '2026-11-16T12:00:00.000Z';

export async function seedJournal(db: LocalDatabase, target: number | undefined = 13) {
  const repository = new LocalRepository(db);
  for (const id of ['alice', 'lucas', 'emma', 'hugo']) {
    await repository.createPlayer({
      id,
      displayName: id,
      color: '#153e35',
      createdAt: timestamp,
      updatedAt: timestamp,
    });
  }
  for (const [id, members] of [
    ['blue', ['alice', 'lucas']],
    ['red', ['emma', 'hugo']],
  ] as const) {
    await repository.saveTeam(
      { id, name: id, color: '#153e35', createdAt: timestamp, updatedAt: timestamp },
      members,
    );
  }
  await repository.saveGame({
    id: 'journal-fixture',
    slug: 'journal-fixture',
    name: 'Journal fixture',
    state: 'coming_soon',
  });
  const definition: JsonObject = {
    schemaVersion: 1,
    id: 'journal-fixture',
    rulesetVersion: '1',
    supportedModes: ['teams', 'individual', 'cooperative', 'mixed'],
    fields: [{ id: 'points', minimum: 0, maximum: 6, integer: true }],
    score: { op: 'input', field: 'points' },
    initialScore: 0,
    objective: { direction: 'highest', ...(target === undefined ? {} : { target }) },
    ties: 'shared',
  };
  await repository.publishGameVersion({
    id: 'fixture-v1',
    gameId: 'journal-fixture',
    rulesetVersion: '1',
    schemaVersion: 1,
    definition,
    publishedAt: timestamp,
  });
  return repository.createMatch({
    id: 'match',
    gameVersionId: 'fixture-v1',
    playerIds: ['alice', 'lucas', 'emma', 'hugo'],
    teamIds: ['blue', 'red'],
    organizerPlayerId: 'alice',
    mode: 'teams',
    settings: {},
    createdAt: timestamp,
  });
}

export async function seedCatalog(db: LocalDatabase) {
  await seedJournal(db);
  const catalog = new CatalogRepository(db);
  await catalog.initialize(timestamp);
  return catalog;
}

export function individualMatch(id: string, versionId: string, playerIds = ['alice', 'lucas']) {
  return {
    id,
    versionId,
    mode: 'individual' as const,
    playerIds,
    teams: [],
    organizerPlayerId: 'alice',
    cooperativeName: '',
    createdAt: timestamp,
  };
}

/** Re-read the journal so corrections, undo and reopening use the persisted sequence. */
export async function startGame(db: LocalDatabase, matchId: string) {
  const journal = new MatchJournal(db);
  async function submit(action: JournalAction) {
    const view = await journal.read(matchId);
    return journal.submit({
      matchId,
      eventId: crypto.randomUUID(),
      commandId: crypto.randomUUID(),
      expectedVersion: view.projection.lastEventSequence,
      actorPlayerId: 'alice',
      deviceId: 'test-device',
      timestamp,
      action,
    });
  }
  await submit({ type: 'start' });
  return { journal, submit };
}

/** Start an atomic round form with stable IDs for retries and concurrent submissions. */
export async function startRound(db: LocalDatabase, id: string, versionId: string) {
  await seedCatalog(db);
  const match = await new DeclarativeRepository(db).create(
    individualMatch(id, versionId, ['alice', 'lucas', 'emma']),
  );
  await db.readOrCreateDeviceId('test-device');
  const journal = new MatchJournal(db);
  await journal.submit({
    matchId: match.id,
    eventId: 'start',
    commandId: 'start',
    expectedVersion: 0,
    actorPlayerId: 'alice',
    deviceId: 'test-device',
    timestamp,
    action: { type: 'start' },
  });
  return { journal, match };
}

export async function finishJournal(db: LocalDatabase, prefix: string, deviceId: string) {
  const journal = new MatchJournal(db);
  const actions = [
    { type: 'start' },
    ...[6, 6, 1].map((points) => ({ type: 'record', ownerId: 'blue', values: { points } })),
  ];
  for (const [index, action] of actions.entries()) {
    await journal.submit({
      matchId: 'match',
      eventId: `${prefix}-event-${index + 1}`,
      commandId: `${prefix}-command-${index + 1}`,
      expectedVersion: index,
      actorPlayerId: 'alice',
      deviceId,
      timestamp,
      action,
    });
  }
  return journal;
}
