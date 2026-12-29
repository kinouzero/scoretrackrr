import { openDatabase } from '../fixtures/database';
import { describe, expect, it, vi } from 'vitest';
import { MAX_JOURNAL_EVENTS, MAX_SCORING_EVENTS } from '#lib/domain/journal';
import { submitJournalBatch } from '#lib/storage/journal-batch';
import { findActiveMatch } from '#lib/storage/match-navigation';
import { dashboardResults } from '#lib/storage/statistics';
import { MatchJournal, seedJournal, startGame, timestamp } from '../fixtures/journal';

describe('journal boundaries', () => {
  it('prevents empty, overflowing and wrong-game batches from making partial writes', async () => {
    const db = openDatabase();
    const match = await seedJournal(db);
    const journal = new MatchJournal(db);
    const request = {
      matchId: match.id,
      gameId: match.rulesSnapshot.gameId,
      actorPlayerId: 'alice',
      deviceId: 'phone',
      timestamp,
      expectedVersion: 0,
      actions: [{ type: 'start' as const }],
    };
    await expect(submitJournalBatch(db, journal, { ...request, actions: [] })).rejects.toThrow(
      'invalid_command',
    );
    await expect(
      submitJournalBatch(db, journal, { ...request, expectedVersion: MAX_SCORING_EVENTS }),
    ).rejects.toThrow('history_limit');
    await expect(submitJournalBatch(db, journal, { ...request, gameId: 'darts' })).rejects.toThrow(
      'invalid_command',
    );
    expect((await journal.read(match.id)).projection).toMatchObject({
      status: 'draft',
      lastEventSequence: 0,
    });
  });
  it('rejects a capped event read when the journal has more rows than can be replayed', async () => {
    const db = openDatabase();
    const match = await seedJournal(db);
    const read = vi
      .spyOn(db.Collection.prototype, 'toArray')
      .mockResolvedValueOnce(Array(MAX_JOURNAL_EVENTS + 1).fill({ matchId: match.id }));
    try {
      await expect(new MatchJournal(db).inspect(match.id)).rejects.toThrow('history_limit');
    } finally {
      read.mockRestore();
    }
  });
  it('resumes the preferred game when the selected one is gone, preserving its exported event IDs', async () => {
    const db = openDatabase();
    const match = await seedJournal(db);
    const { journal } = await startGame(db, match.id);
    expect((await findActiveMatch(db, 'missing', match.id))?.id).toBe(match.id);
    const file = JSON.parse(await journal.exportMatch(match.id));
    expect(file.events).toEqual(await db.scoreEvents.toArray());
    expect(file.events).toHaveLength(1);
    expect((await journal.history({ from: timestamp })).items).toHaveLength(1);
    expect(
      (await journal.history({ from: timestamp, until: '2026-11-17T00:00:00.000Z' })).items,
    ).toHaveLength(1);
    expect((await journal.history({ until: timestamp })).items).toHaveLength(0);
    await expect(journal.history({ from: timestamp, until: timestamp })).rejects.toThrow(
      'invalid_record',
    );
  });
  it('skips stale finished markers when the persisted events contain no finished game', async () => {
    const db = openDatabase();
    await seedJournal(db);
    await db.matches.update('match', { status: 'finished' });
    const journal = new MatchJournal(db);
    await expect(dashboardResults(journal)).resolves.toEqual([]);
  });
  it('checks cancellation again after reading each page', async () => {
    const db = openDatabase();
    const match = await seedJournal(db);
    const journal = new MatchJournal(db);
    const signal = new AbortController();
    const projection = (await journal.read(match.id)).projection;
    vi.spyOn(journal, 'finishedPage').mockImplementationOnce(async () => {
      signal.abort();
      return { items: [{ match, projection }], hasMore: false, nextCursor: undefined };
    });
    await expect(dashboardResults(journal, signal.signal)).rejects.toThrow('STATS_CANCELLED');
  });
  it('handles saved projections with a single winner field or a draw without a winners array', async () => {
    const db = openDatabase();
    const original = await seedJournal(db);
    const journal = new MatchJournal(db);
    const match = { ...original, status: 'finished' as const };
    const projection = {
      matchId: match.id,
      totals: { blue: 1, red: 1 },
      status: match.status,
      lastEventSequence: 3,
    };
    vi.spyOn(journal, 'finishedPage').mockResolvedValueOnce({
      items: [
        { match, projection },
        {
          match: { ...match, id: 'second' },
          projection: {
            ...projection,
            matchId: 'second',
            winnerId: 'red',
            totals: { red: 2, blue: 1 },
          },
        },
      ],
      hasMore: false,
      nextCursor: undefined,
    });
    const rows = await dashboardResults(journal);
    expect(rows.map((row) => row.teams.map((team) => team.outcome))).toEqual([
      ['draws', 'draws'],
      ['losses', 'wins'],
    ]);
    expect(rows[1]!.players.map((p) => p.outcome)).toEqual(['losses', 'losses', 'wins', 'wins']);
  });
});
