import { openDatabase } from '../fixtures/database';
import { describe, expect, it } from 'vitest';
import { competitionProgress, eligibleGames, type Competition } from '#lib/storage/competitions';
import { meleeRounds, partnerRounds, swissRound } from '#lib/storage/pairings';
import { seedJournal, timestamp } from '../fixtures/journal';

const event: Competition = {
  id: 'event',
  name: 'Cup',
  format: 'league',
  teams: true,
  gameId: '',
  members: [
    { id: 'blue', name: 'Blue' },
    { id: 'red', name: 'Red' },
  ],
  matchIds: [],
  closed: false,
};
describe('competition edge cases', () => {
  it('awards tied points when an older league result has no recorded winners', async () => {
    const original = await seedJournal(openDatabase());
    const match = { ...original, status: 'finished' as const };
    const projection = {
      matchId: match.id,
      status: match.status,
      totals: { blue: 2, red: 2 },
      lastEventSequence: 4,
    };
    const standings = competitionProgress({ ...event, matchIds: [match.id] }, [
      { match, projection },
    ]);
    expect(standings.table.map((p) => [p.rank, p.points, p.wins])).toEqual([
      [1, 1, 0],
      [1, 1, 0],
    ]);
    expect(standings.champion).toBeUndefined();
  });
  it('has no champion before a knockout draw has any entrants', () => {
    expect(competitionProgress({ ...event, format: 'knockout', members: [] }, [])).toMatchObject({
      champion: undefined,
      table: [],
      played: [],
    });
  });
  it('balances opening pairs without redrawing the partnerships or byes in any mêlée', () => {
    for (let size = 4; size <= 16; size++) {
      const ids = Array.from({ length: size }, (_, i) => String(i));
      const original = [...partnerRounds(ids)];
      const days = [...meleeRounds(ids, true)];
      expect([...meleeRounds(ids)]).toEqual(original);
      expect(days).toHaveLength(size % 2 ? size : size - 1);
      for (const [index, day] of days.entries()) {
        expect(day).toEqual({
          ...original[index],
          pairs: expect.arrayContaining(original[index]!.pairs),
        });
        expect(day.pairs).toHaveLength(Math.floor(size / 2));
      }
      const starts = ids.map((id) => days.filter(({ pairs }) => pairs[0]!.includes(id)).length);
      // At four, any two opening teams share a player. The only schedules
      // are a star (3/1/1/1) or a triangle (2/2/2/0). Let everyone open.
      expect(Math.min(...starts)).toBe(size % 2 ? 2 : 1);
      expect(Math.max(...starts)).toBe(size === 4 ? 3 : 2);
    }
  });
  it('moves a Swiss bye to the next-lowest eligible seed', () => {
    const ids = ['a', 'b', 'c', 'd', 'e'];
    const rests = new Set(['e', 'd']);
    const opponents = new Map(ids.map((id) => [id, new Set<string>()]));
    const { pairs, bye } = swissRound(
      ids.map((id, i) => ({ id, points: 4 - i })),
      opponents,
      rests,
    );
    expect(bye).toBe('c');
    expect(pairs.flat().sort()).toEqual(['a', 'b', 'd', 'e']);
    expect(rests.has('c')).toBe(true);
  });
  it('prevents games with empty teams or more than 256 active players', () => {
    const members = Array.from({ length: 9 }, (_, i) => ({ id: 'side-' + i, name: 'Team ' + i }));
    const night = { ...event, format: 'night' as const, members };
    const profile = { color: '#123456', createdAt: timestamp, updatedAt: timestamp };
    const teams = new Map(members.map((team) => [team.id, { ...team, ...profile }]));
    const teamMembers = ({ id }: { id: string }) =>
      Array.from({ length: 32 }, (_, i) => id + '-' + i);
    const players = new Map(
      members.flatMap(teamMembers).map((id) => [id, { ...profile, id, displayName: id }]),
    );
    expect(eligibleGames(night, { teams, players, teamMembers: () => [] })).toEqual([]);
    expect(eligibleGames(night, { teams, players, teamMembers })).toEqual([]);
    expect(
      eligibleGames(
        { ...night, active: members.slice(0, 8).map((team) => team.id) },
        { teams, players, teamMembers },
      ),
    ).toContain('petanque');
  });
});
