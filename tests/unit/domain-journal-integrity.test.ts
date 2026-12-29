import { describe, expect, it } from 'vitest';
import {
  parseJournalAction,
  replayJournal,
  validatePeerAttribution,
} from '../../src/lib/domain/journal';
import { encodePeerJournal, decodePeerJournal } from '../../src/lib/domain/peer-journal';
import { encodePeerView, decodePeerView } from '../../src/lib/domain/peer-view';
import { rematchOrder } from '../../src/lib/domain/rematch';
import { scoreSlots } from '../../src/lib/domain/score-slots';
import { openDatabase } from '../fixtures/database';
import { seedJournal, timestamp, finishJournal } from '../fixtures/journal';

const transfer = {
  type: 'authority_transfer',
  deviceId: 'b',
  transferId: 'offer',
  playerId: 'emma',
  epoch: 1,
};
const first = {
  id: 'start',
  commandId: 'start',
  matchId: 'match',
  sequence: 1,
  deviceId: 'a',
  actorPlayerId: 'alice',
  timestamp,
  payload: { journalVersion: 1, action: { type: 'start' } },
};
describe('untrusted score journal', () => {
  it.each([
    { value: [] },
    { value: { type: 'undo', targetEventId: ' ' } },
    { value: { ...transfer, epoch: 0 } },
  ])('rejects malformed action $value', ({ value }) => {
    expect(() => parseJournalAction(value)).toThrow('invalid_action');
  });
  it('rejects malformed events and organizer self-attribution', async () => {
    const match = await seedJournal(openDatabase());
    expect(() => replayJournal({ ...match, version: 1 }, JSON.parse('[null]'))).toThrow(
      'invalid_journal',
    );
    expect(() =>
      validatePeerAttribution(
        match,
        { type: 'pause' },
        { playerId: 'alice', sessionId: 'a', permissionRevision: 1, role: 'manager' },
      ),
    ).toThrow('invalid_action');
  });
  it.each([
    ['start', true],
    ['pause', false],
    ['resume', true],
    ['undo', false],
    ['authority_transfer', true],
  ] as const)('rejects an invalid %s transition on replay', async (type, running) => {
    const match = await seedJournal(openDatabase());
    const action =
      type === 'authority_transfer'
        ? { ...transfer, epoch: 2 }
        : type === 'undo'
          ? { type, targetEventId: 'missing' }
          : { type };
    const event = {
      ...first,
      id: 'next',
      commandId: 'next',
      sequence: running ? 2 : 1,
      payload: { journalVersion: 1, action },
      ...(type === 'undo' ? { supersedesId: 'missing' } : {}),
    };
    const events = running ? [first, event] : [event];
    expect(() => replayJournal({ ...match, version: events.length }, events)).toThrow(
      'invalid_transition',
    );
  });
  it('keeps non-scoring undo out of score slots and rejects orphan score corrections', () => {
    expect(
      scoreSlots([{ event: first, action: { type: 'undo', targetEventId: 'finish' } }]),
    ).toEqual([]);
    expect(() =>
      scoreSlots([
        {
          event: first,
          action: {
            type: 'correct',
            targetEventId: 'missing',
            replacement: { type: 'record', ownerId: 'blue', values: { points: 1 } },
          },
        },
      ]),
    ).toThrow('invalid_event');
  });
  it('uses the game winners for older projections and disallows cancelling a finished match', async () => {
    const db = openDatabase();
    await seedJournal(db);
    const journal = await finishJournal(db, 'played', 'a');
    const { match, journal: view } = await journal.inspect('match');
    expect(
      rematchOrder(match, { ...view, projection: { ...view.projection, winnerIds: undefined } }),
    ).toEqual(['red', 'blue']);
    await expect(
      journal.submit({
        matchId: match.id,
        eventId: 'cancel',
        commandId: 'cancel',
        actorPlayerId: 'alice',
        deviceId: 'a',
        timestamp,
        expectedVersion: 4,
        action: { type: 'cancel' },
      }),
    ).rejects.toThrow('invalid_transition');
  });
});

describe('peer packets', () => {
  it.each([
    ['nested arrays', '['.repeat(25) + '0' + ']'.repeat(25)],
    ['a reserved key', '{"constructor":{}}'],
    ['an oversized string', JSON.stringify('x'.repeat(4097))],
  ])('rejects %s before replay', (_, packet) => {
    expect(() => decodePeerJournal(packet)).toThrow('INVALID_PEER_JOURNAL');
  });
  it('validates match dates, player names and team membership independently', async () => {
    const match = await seedJournal(openDatabase());
    const packet = JSON.parse(encodePeerJournal(match, []));
    for (const change of [
      { createdAt: 'yesterday' },
      { playersSnapshot: [{ ...packet.match.playersSnapshot[0], displayName: ' ' }] },
      { teamsSnapshot: [{ ...packet.match.teamsSnapshot[0], playerIds: [null] }] },
    ])
      expect(() =>
        decodePeerJournal(JSON.stringify({ ...packet, match: { ...packet.match, ...change } })),
      ).toThrow('INVALID_PEER_JOURNAL');
  });
  it('shows player names and fallback identifiers but requires a known winner for completed views', async () => {
    const match = await seedJournal(openDatabase());
    const named = {
      ...match,
      mode: 'individual' as const,
      teamsSnapshot: [],
      rulesSnapshot: { ...match.rulesSnapshot, name: 'Challenge' },
    };
    const projection = {
      matchId: match.id,
      status: 'in_progress' as const,
      lastEventSequence: 1,
      totals: { alice: 2, other: 1 },
    };
    const packet = decodePeerView(encodePeerView(named, projection));
    expect(packet.rules.name).toBe('Challenge');
    expect(packet.owners.map((o) => o.name)).toEqual(['alice', 'other']);
    expect(packet.winnerIds).toEqual([]);
    const finished = { ...packet, status: 'finished', winnerIds: ['alice'] };
    expect(decodePeerView(JSON.stringify(finished))).toEqual(finished);
    for (const invalid of [
      { ...finished, winnerIds: [] },
      { ...finished, winnerIds: ['absent'] },
      { ...packet, options: { legs: 2 } },
    ]) {
      expect(() => decodePeerView(JSON.stringify(invalid))).toThrow('INVALID_VIEW');
    }
  });
  it.each(['{', ' '.repeat(65537)])('rejects invalid or oversized score views', (text) => {
    expect(() => decodePeerView(text)).toThrow('INVALID_VIEW');
  });
});
