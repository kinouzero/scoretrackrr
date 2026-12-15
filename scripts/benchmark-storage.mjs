import { createServer } from 'vite';
import { chromium } from '@playwright/test';
import { fileURLToPath } from 'node:url';
const root = fileURLToPath(new URL('../', import.meta.url));
let server, browser;
try {
  server = await createServer({ root, logLevel: 'error', server: { host: '127.0.0.1', port: 0 } });
  await server.listen();
  browser = await chromium.launch();
  const context = await browser.newContext({ serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.goto(server.resolvedUrls.local[0]);
  const results = await page.evaluate(async () => {
    const [{ LocalDatabase }, { LocalRepository }, { presetParticipants }] = await Promise.all([
      import('/src/lib/storage/database.ts'),
      import('/src/lib/storage/repository.ts'),
      import('/src/lib/storage/preset-participants.ts'),
    ]);
    // Every record lives in this fresh context and dedicated disposable database.
    const db = new LocalDatabase(`scoretrackrr-benchmark-${crypto.randomUUID()}`);
    const repository = new LocalRepository(db),
      teamIds = [],
      at = new Date().toISOString();
    try {
      for (let n = 0; n < 16; n++) {
        const ids = [`member-${n}-a`, `member-${n}-b`];
        for (const id of ids)
          await repository.createPlayer({
            id,
            displayName: id,
            color: '#2459d3',
            isGuest: true,
            createdAt: at,
            updatedAt: at,
          });
        const id = `team-${n}`;
        teamIds.push(id);
        await repository.saveTeam(
          { id, name: id, color: '#2459d3', createdAt: at, updatedAt: at },
          ids,
        );
      }
      // Reference the previous sequential read pattern; production uses the batched loader.
      const sequential = async (ids) =>
        db.transaction('r', db.players, db.teams, db.teamMemberships, async () => {
          const rosters = [];
          for (const id of ids) {
            const team = await db.teams.get(id);
            const rows = (await db.teamMemberships.where('teamId').equals(id).toArray()).filter(
              (row) => !row.leftAt,
            );
            const memberIds = rows.map((row) => row.playerId);
            const members = await db.players.bulkGet(
              (team.memberOrder ?? [...memberIds].sort()).filter((id) => memberIds.includes(id)),
            );
            rosters.push({ team, members });
          }
          return { players: [], rosters };
        });
      const measure = async (fn) => {
        const start = performance.now();
        await fn();
        return performance.now() - start;
      };
      const median = (values) => [...values].sort((a, b) => a - b)[Math.floor(values.length / 2)];
      const output = [];
      for (const count of [1, 4, 16]) {
        const ids = teamIds.slice(0, count);
        if (
          JSON.stringify(await sequential(ids)) !==
          JSON.stringify(await presetParticipants(db, [], ids))
        )
          throw new Error('Roster results differ');
        for (let n = 0; n < 3; n++) {
          await sequential(ids);
          await presetParticipants(db, [], ids);
        }
        const before = [],
          after = [];
        for (let n = 0; n < 20; n++) {
          if (n % 2) {
            after.push(await measure(() => presetParticipants(db, [], ids)));
            before.push(await measure(() => sequential(ids)));
          } else {
            before.push(await measure(() => sequential(ids)));
            after.push(await measure(() => presetParticipants(db, [], ids)));
          }
        }
        output.push({
          teams: count,
          samples: 20,
          sequentialMedianMs: median(before),
          batchedMedianMs: median(after),
        });
      }
      const [{ CatalogRepository }, { DeclarativeRepository }, { MatchJournal }] =
        await Promise.all([
          import('/src/lib/storage/catalog.ts'),
          import('/src/lib/storage/declarative.ts'),
          import('/src/lib/storage/journal.ts'),
        ]);
      await new CatalogRepository(db).initialize(at);
      const players = ['member-0-a', 'member-0-b'];
      const journal = new MatchJournal(db);
      const match = await new DeclarativeRepository(db).create({
        id: 'benchmark-x01',
        versionId: 'x01-301-double-v1',
        mode: 'individual',
        playerIds: players,
        teams: [],
        organizerPlayerId: players[0],
        cooperativeName: '',
        createdAt: at,
      });
      const action = (sequence) =>
        sequence === 1
          ? { type: 'start' }
          : {
              type: 'record',
              ownerId: players[Math.floor((sequence - 2) / 3) % 2],
              values: { sector: 0, multiplier: 1 },
            };
      const defaults = {
        matchId: match.id,
        deviceId: 'benchmark',
        actorPlayerId: players[0],
        timestamp: at,
      };
      let version = 0;
      const submissions = [];
      for (const size of [10, 100, 500, 995]) {
        const rows = [];
        while (version < size) {
          const sequence = ++version;
          rows.push({
            ...defaults,
            id: crypto.randomUUID(),
            commandId: crypto.randomUUID(),
            sequence,
            payload: { journalVersion: 1, action: action(sequence) },
          });
        }
        await db.scoreEvents.bulkAdd(rows);
        await db.matches.update(match.id, { version, status: 'in_progress' });
        await journal.read(match.id);
        const samples = [];
        for (let i = 0; i < 5; i++) {
          const input = {
            ...defaults,
            eventId: crypto.randomUUID(),
            commandId: crypto.randomUUID(),
            action: action(version + 1),
            expectedVersion: version,
          };
          samples.push(await measure(() => journal.submit(input)));
          version++;
        }
        const rebuilt = await journal.rebuild(match.id, version);
        if (rebuilt.state.eventCount !== version - 1 || rebuilt.projection.status !== 'in_progress')
          throw new Error('Unexpected X01 replay');
        submissions.push({
          initialEvents: size,
          samples: samples.length,
          medianMs: median(samples),
        });
      }
      return { rosters: output, submissions };
    } finally {
      db.close();
      await db.delete();
    }
  });
  console.log(
    JSON.stringify(
      {
        runtime: 'Chromium native IndexedDB',
        browser: browser.version(),
        node: process.version,
        results,
      },
      null,
      2,
    ),
  );
  await context.close();
} finally {
  await browser?.close();
  await server?.close();
}
