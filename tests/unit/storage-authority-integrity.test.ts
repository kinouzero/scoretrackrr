import { openDatabase } from '../fixtures/database';
import { describe, expect, it, vi } from 'vitest';
import * as peer from '#lib/domain/peer-journal';
import { AuthorityRepository } from '#lib/storage/authority';
import { createRematch } from '#lib/storage/rematch';
import { MatchJournal, seedJournal, startGame, timestamp } from '../fixtures/journal';

const sender = 'test-device';
const receiver = 'receiver';
const offer = {
  matchId: 'match',
  playerId: 'alice',
  deviceId: sender,
  targetPlayerId: 'emma',
  targetSessionId: 'channel',
  transferId: 'transfer',
  expectedVersion: 1,
};
const permission = {
  matchId: 'match',
  organizerPlayerId: 'alice',
  deviceId: sender,
  playerId: 'emma',
  sessionId: 'channel',
  role: 'manager' as const,
  expectedRevision: 0,
};
const ready = {
  matchId: 'match',
  sessionId: 'channel',
  transferId: 'transfer',
  targetDeviceId: receiver,
};

async function outgoing() {
  const db = openDatabase();
  await seedJournal(db);
  await db.readOrCreateDeviceId(sender);
  const { journal } = await startGame(db, 'match');
  return { db, journal, repository: new AuthorityRepository(db) };
}

async function handoff() {
  const source = await outgoing();
  await source.journal.setPeerPermission(permission);
  await source.repository.prepare(offer);
  const packet = async () => {
    const { match, journal } = await source.journal.inspect('match');
    return peer.encodePeerJournal(
      match,
      journal.audit.map((entry) => entry.event),
    );
  };
  const initial = await packet();
  await source.repository.ready(ready);
  await source.repository.commit('match', 'transfer', sender, timestamp);
  const incoming = await packet();

  const db = openDatabase();
  await db.readOrCreateDeviceId(receiver);
  const repository = new AuthorityRepository(db);
  const stage = (text = initial, playerId = 'emma', deviceId = receiver) =>
    repository.stage('transfer', text, deviceId, timestamp, 1, playerId);
  const activate = (text = incoming) => repository.activate(text, receiver);
  return { db, repository, initial, incoming, stage, activate };
}

describe('authority transfer integrity', () => {
  it('pins the organizer, authorized session and destination until cancellation', async () => {
    const { db, journal, repository } = await outgoing();
    await expect(repository.prepare({ ...offer, deviceId: 'unknown' })).rejects.toThrow(
      'unauthorized',
    );
    await expect(repository.prepare({ ...offer, playerId: 'lucas' })).rejects.toThrow(
      'unauthorized',
    );
    await expect(repository.prepare(offer)).rejects.toThrow('unauthorized');
    await expect(
      journal.submit({
        matchId: 'match',
        commandId: 'transfer',
        eventId: 'transfer',
        actorPlayerId: 'alice',
        deviceId: sender,
        expectedVersion: 1,
        timestamp,
        action: {
          type: 'authority_transfer',
          transferId: 'transfer',
          deviceId: receiver,
          playerId: 'emma',
          epoch: 1,
        },
      }),
    ).rejects.toThrow('unauthorized');
    await journal.setPeerPermission(permission);
    await repository.prepare(offer);
    await repository.ready(ready);
    await expect(repository.ready({ ...ready, targetDeviceId: 'different' })).rejects.toThrow(
      'unauthorized',
    );
    await expect(repository.cancel('match', 'transfer', 'unknown')).rejects.toThrow('unauthorized');
    await expect(repository.commit('match', 'transfer', 'unknown', timestamp)).rejects.toThrow(
      'unauthorized',
    );
    for (const deviceId of [sender, receiver]) {
      await expect(
        journal.setPeerPermission({ ...permission, deviceId, role: 'viewer', expectedRevision: 1 }),
      ).rejects.toThrow('unauthorized');
    }
    expect(await db.matchAuthorities.get('match')).toMatchObject({
      state: 'prepared',
      targetDeviceId: receiver,
    });
    expect(await db.scoreEvents.count()).toBe(1);
  });

  it('retries an identical staged packet but refuses another recipient or an unrelated device', async () => {
    const { db, initial, stage, activate } = await handoff();
    await expect(stage(initial, 'emma', 'unknown')).rejects.toThrow('unauthorized');
    await expect(stage(initial, 'alice')).rejects.toThrow('conflict');
    await expect(activate(initial)).rejects.toThrow('unauthorized');
    const accepted = await stage();
    expect(await stage()).toEqual(accepted);
    await expect(stage(initial, 'lucas')).rejects.toThrow('conflict');
    await db.peerReplicas.update('transfer', { targetPlayerId: 'hugo' });
    await expect(activate()).rejects.toThrow('unauthorized');
    expect(await db.matches.count()).toBe(0);
    expect(await db.peerReplicas.count()).toBe(1);
  });

  it('refuses slug collisions, divergent local prefixes and event IDs belonging to another game', async () => {
    const { db, initial, stage } = await handoff();
    const { match, events } = peer.decodePeerJournal(initial);
    await db.games.add({
      id: 'local',
      name: 'Existing game',
      slug: match.rulesSnapshot.gameId,
      state: 'available',
    });
    await expect(stage()).rejects.toThrow('conflict');
    await db.games.delete('local');
    const event = events[0]!;
    await db.scoreEvents.add({ ...event, matchId: 'other' });
    await expect(stage()).rejects.toThrow('conflict');
    await db.scoreEvents.update(event.id, { matchId: match.id, commandId: 'local' });
    await expect(stage()).rejects.toThrow('conflict');
    expect(await db.peerReplicas.count()).toBe(0);
    expect(await db.scoreEvents.get(event.id)).toMatchObject({ commandId: 'local' });
  });

  it('checks both immutable snapshots and event identity even when the displayed scores agree', async () => {
    const { db, incoming, stage, activate } = await handoff();
    await stage();
    const { match, events } = peer.decodePeerJournal(incoming);
    const changed = { ...match, createdAt: '2026-11-15T12:00:00.000Z' };
    const divergent = [{ ...events[0]!, commandId: 'different' }, ...events.slice(1)];
    await expect(activate(peer.encodePeerJournal(changed, events))).rejects.toThrow('conflict');
    await expect(activate(peer.encodePeerJournal(match, divergent))).rejects.toThrow('conflict');
    await db.matches.add(changed);
    await expect(activate()).rejects.toThrow('conflict');
    await db.matches.put(match);
    await db.scoreEvents.add(divergent[0]!);
    await expect(activate()).rejects.toThrow('conflict');
    await db.scoreEvents.add(divergent[1]!);
    await expect(activate()).rejects.toThrow('conflict');
    expect(await db.scoreEvents.get(events[0]!.id)).toMatchObject({ commandId: 'different' });
    expect(await db.matchAuthorities.count()).toBe(0);
  });

  it('rechecks the stored rules at activation after an otherwise successful offer', async () => {
    const { db, initial, stage, activate } = await handoff();
    await stage();
    const { match } = peer.decodePeerJournal(initial);
    await db.gameVersions.add({
      ...match.rulesSnapshot,
      definition: { ...match.rulesSnapshot.definition, initialScore: 42 },
    });
    await expect(activate()).rejects.toThrow('conflict');
    expect(await db.matches.count()).toBe(0);
    expect(await db.scoreEvents.count()).toBe(0);
  });

  it.each(['stage', 'activate'] as const)(
    'rejects a divergent score projection on independent replay during %s',
    async (phase) => {
      const { db, initial, incoming, stage, activate } = await handoff();
      const base = peer.decodePeerJournal(initial);
      await db.matches.add(base.match);
      if (phase === 'activate') await stage();
      // Simulate a damaged projection at the decoder boundary while keeping the local replay real.
      const decoded = phase === 'stage' ? base : peer.decodePeerJournal(incoming);
      const owners = decoded.view.owners.map((owner) => ({ ...owner, total: 99 }));
      const read = vi
        .spyOn(peer, 'decodePeerJournal')
        .mockReturnValueOnce({ ...decoded, view: { ...decoded.view, owners } });
      try {
        await expect(phase === 'stage' ? stage() : activate()).rejects.toThrow('conflict');
      } finally {
        read.mockRestore();
      }
      expect(await db.matches.get('match')).toEqual(base.match);
      expect(await db.matchAuthorities.count()).toBe(0);
      expect(await db.scoreEvents.count()).toBe(0);
    },
  );

  it('restores the current owner after cancelling a second handoff and blocks unauthorized deletion or rematch', async () => {
    const { db, repository, stage, activate } = await handoff();
    await stage();
    await activate();
    const journal = new MatchJournal(db);
    await journal.setPeerPermission({
      ...permission,
      organizerPlayerId: 'emma',
      playerId: 'lucas',
      deviceId: receiver,
    });
    await repository.prepare({
      ...offer,
      playerId: 'emma',
      deviceId: receiver,
      targetPlayerId: 'lucas',
      transferId: 'second',
      expectedVersion: 2,
    });
    await repository.cancel('match', 'second', receiver);
    expect(await db.matchAuthorities.get('match')).toEqual({
      matchId: 'match',
      playerId: 'emma',
      state: 'active',
      deviceId: receiver,
      epoch: 1,
    });
    for (const [index, points] of [6, 6, 1].entries()) {
      await journal.submit({
        matchId: 'match',
        commandId: 'score-' + index,
        eventId: 'score-' + index,
        actorPlayerId: 'emma',
        deviceId: receiver,
        expectedVersion: 2 + index,
        timestamp,
        action: { type: 'record', ownerId: 'red', values: { points } },
      });
    }
    const unauthorized = { actorPlayerId: 'emma', deviceId: sender, expectedVersion: 5 };
    await expect(
      createRematch(db, { ...unauthorized, id: 'again', sourceId: 'match', createdAt: timestamp }),
    ).rejects.toThrow('unauthorized');
    await expect(journal.deleteMatch({ ...unauthorized, matchId: 'match' })).rejects.toThrow(
      'unauthorized',
    );
    // A copy restored on a different device may have lost its local authority row.
    await db.matchAuthorities.delete('match');
    await db.deviceSettings.update('deviceId', { value: 'restored-device' });
    await expect(
      journal.deleteMatch({ ...unauthorized, deviceId: receiver, matchId: 'match' }),
    ).rejects.toThrow('unauthorized');
    expect((await journal.read('match')).projection.winnerIds).toEqual(['red']);
  });
});
