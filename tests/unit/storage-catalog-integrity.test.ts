import { describe, expect, it } from 'vitest';
import { catalogGameId, gameCatalog } from '#lib/domain/games/catalog';
import { cricketVersion } from '#lib/domain/games/cricket';
import { x01Version } from '#lib/domain/games/darts';
import { farkleVersion } from '#lib/domain/games/farkle';
import { flip7Version } from '#lib/domain/games/flip7';
import { four21Version } from '#lib/domain/games/four21';
import { molkkyVersion } from '#lib/domain/games/molkky';
import { petanqueVersion } from '#lib/domain/games/petanque';
import { scoreSheetVersion } from '#lib/domain/games/score-sheets';
import { sixNimmtVersion } from '#lib/domain/games/six-nimmt';
import { skullKingVersion } from '#lib/domain/games/skull-king';
import { timesUpVersion } from '#lib/domain/games/times-up';
import { yamsVersion } from '#lib/domain/games/yams';
import { CatalogRepository } from '#lib/storage/catalog';
import { openDatabase } from '../fixtures/database';
import { timestamp } from '../fixtures/journal';

describe('catalog integrity after an update', () => {
  it.each([
    scoreSheetVersion('skyjo', timestamp),
    petanqueVersion(11, timestamp, 'teams'),
    farkleVersion(5000, 0, timestamp),
    x01Version(301, true, timestamp),
    cricketVersion(true, timestamp),
    timesUpVersion(timestamp),
    sixNimmtVersion(timestamp),
    molkkyVersion(timestamp),
    flip7Version(timestamp),
    skullKingVersion(timestamp),
    four21Version(timestamp),
    yamsVersion(true, timestamp),
  ])('rolls back initialization rather than rewriting the rules of $id', async (version) => {
    const db = openDatabase();
    const altered = { ...version, definition: { ...version.definition, extra: true } };
    await db.gameVersions.add(altered);
    await expect(new CatalogRepository(db).initialize(timestamp)).rejects.toThrow('conflict');
    expect(await db.gameVersions.toArray()).toEqual([altered]);
    expect(await db.games.count()).toBe(0);
  });
  it('refuses to take over a custom game occupying a built-in identifier', async () => {
    const db = openDatabase();
    await db.games.add({
      id: 'molkky',
      slug: 'molkky',
      name: 'House rules',
      state: 'available',
      origin: 'custom',
    });
    await expect(new CatalogRepository(db).initialize(timestamp)).rejects.toThrow('conflict');
    expect((await db.games.get('molkky'))?.name).toBe('House rules');
  });
  it('lists all versions under their own family, including a placeholder without a version', async () => {
    const db = openDatabase();
    const catalog = new CatalogRepository(db);
    await catalog.initialize(timestamp);
    await db.games.add({ id: 'preview', slug: 'preview', name: 'Preview', state: 'coming_soon' });
    const first = await catalog.list();
    expect(first.hasMore).toBe(true);
    const second = await catalog.list({ page: 1 });
    expect(second.hasMore).toBe(false);
    const items = [...first.items, ...second.items];
    expect(new Set(items.map((item) => item.id)).size).toBe(gameCatalog.length + 1);
    expect(items).toHaveLength(gameCatalog.length + 1);
    expect(items.find((game) => game.id === 'preview')?.versions).toEqual([]);
    const stored = await db.gameVersions.toArray();
    for (const { id, versions } of items) {
      const ids = stored.filter((v) => catalogGameId(v) === id).map((v) => v.id);
      expect(versions.map((v) => v.id).sort(), id).toEqual(ids.sort());
    }
  });
  it('keeps individual and team rules selectable and exports unnamed pétanque versions with the game title', async () => {
    const db = openDatabase();
    const catalog = new CatalogRepository(db);
    await catalog.initialize(timestamp);
    const version = petanqueVersion(13, timestamp, 'teams');
    const { selected, versions } = await catalog.readSetupVersions(version.id);
    expect(selected).toEqual(version);
    expect(versions).toHaveLength(4);
    expect(versions).toContainEqual(petanqueVersion(11, timestamp, 'individual'));
    expect(JSON.parse(await catalog.exportVersion(version.id))).toMatchObject({
      name: 'Pétanque',
      definition: version.definition,
    });
  });
  it('keeps the previous version current when publication would exceed 100 custom versions', async () => {
    const db = openDatabase();
    const catalog = new CatalogRepository(db);
    const input = {
      gameId: 'custom-' + crypto.randomUUID(),
      name: 'Counter',
      minimum: 0,
      maximum: 10,
      initialScore: 0,
      direction: 'highest' as const,
      publishedAt: timestamp,
    };
    const current = await catalog.publishCounter({
      ...input,
      versionId: 'v100',
      rulesetVersion: '100',
    });
    await db.gameVersions.bulkAdd(
      Array.from({ length: 99 }, (_, i) => {
        const rulesetVersion = String(i + 1);
        return {
          ...current,
          id: 'v' + rulesetVersion,
          rulesetVersion,
          definition: { ...current.definition, rulesetVersion },
        };
      }),
    );
    await expect(
      catalog.publishCounter({
        ...input,
        versionId: 'v101',
        rulesetVersion: '101',
        expectedVersionId: current.id,
      }),
    ).rejects.toThrow('invalid_record');
    const setup = await catalog.readSetupVersions(current.id);
    expect(setup.versions).toHaveLength(100);
    expect(setup.selected).toEqual(current);
    expect((await db.games.get(input.gameId))?.currentVersionId).toBe(current.id);
  });
});
