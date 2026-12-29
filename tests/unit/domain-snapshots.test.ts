import { describe, expect, it } from 'vitest';
import { x01Version } from '../../src/lib/domain/games/darts';
import { matchParticipants, participantName } from '../../src/lib/domain/participants';
import { normalizePlayerProfile, playerInitials } from '../../src/lib/domain/players';
import { normalizeLanguage, normalizeTheme } from '../../src/lib/domain/settings';
import { LocalStatistics } from '../../src/lib/domain/statistics';
import { activeTeamPlayer } from '../../src/lib/domain/team-turn';
import {
  activeTeamMembers,
  normalizeTeamProfile,
  restoreLegacyTeam,
} from '../../src/lib/domain/teams';
import { openDatabase } from '../fixtures/database';
import { seedJournal, timestamp } from '../fixtures/journal';

describe('profiles loaded from older or malformed data', () => {
  it.each([
    ['displayName', null],
    ['email', 12],
  ])('rejects a mistyped %s', (key, value) => {
    const profile = { displayName: 'A', color: '#abcdef', [key]: value };
    expect(() => normalizePlayerProfile(profile)).toThrow('INVALID_PLAYER_' + key);
  });
  it('does not make a placeholder profile from invalid names', () => {
    expect(playerInitials('   ')).toBe('');
    expect(() =>
      normalizeTeamProfile(JSON.parse('{"name":null,"color":"#abcdef"}'), ['a']),
    ).toThrow('INVALID_TEAM_name');
  });
  it('restores a team without a revision and excludes former members', () => {
    const team = {
      id: 'red',
      name: 'Reds',
      color: '#ff0000',
      archivedAt: timestamp,
      createdAt: timestamp,
      updatedAt: timestamp,
    };
    const restored = restoreLegacyTeam(team);
    expect(restored).toMatchObject({ revision: 1, id: 'red' });
    expect(restored).not.toHaveProperty('archivedAt');
    const record = { teamId: restored.id, joinedAt: timestamp };
    expect(
      activeTeamMembers([
        { ...record, id: 'first', playerId: 'alice', leftAt: timestamp },
        { ...record, id: 'second', playerId: 'emma' },
      ]).get('red'),
    ).toEqual(['emma']);
  });
  it('rejects unsupported themes and structurally invalid language tags', () => {
    expect(() => normalizeTheme('auto')).toThrow('INVALID_THEME');
    expect(() => normalizeLanguage('en-US-GB')).toThrow('INVALID_LANGUAGE');
  });
});

describe('historical participants', () => {
  it('lists ungrouped players alongside teams without counting mixed sides as a duel', async () => {
    const match = await seedJournal(openDatabase());
    const mixed = {
      ...match,
      mode: 'mixed' as const,
      teamsSnapshot: match.teamsSnapshot.slice(0, 1),
    };
    expect(matchParticipants(mixed)).toBe('blue · emma · hugo');
    expect(participantName(mixed, 'former')).toBe('former');
    const stats = new LocalStatistics();
    stats.add(mixed, { blue: 1, emma: 2 }, ['emma']);
    stats.add(mixed, { blue: 3, emma: 4, former: 5 }, ['former']);
    expect(stats.result().confrontations).toEqual([]);
    expect(stats.result().rows).toContainEqual(
      expect.objectContaining({ name: 'former', wins: 1 }),
    );
  });
  it('does not assign a darts visit to an absent team', async () => {
    const match = await seedJournal(openDatabase());
    const version = x01Version(301, true, timestamp);
    const darts = {
      ...match,
      gameVersionId: version.id,
      rulesSnapshot: version,
      settingsSnapshot: { engineConfig: { mode: 'teams', ownerIds: ['blue', 'red'] } },
    };
    expect(activeTeamPlayer(darts, [], 'green')).toBeUndefined();
  });
});
