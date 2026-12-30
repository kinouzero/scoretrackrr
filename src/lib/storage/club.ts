import type { MatchRecord, PlayerRecord } from '#lib/domain/records';
import type { Backup } from './backup';
import { validateRecord } from './errors';

export type FriendGroup = { id: string; name: string; members: string[] };
export type PlayTable = { name: string; matchId: string };

export function checkNames(rows: { name: string }[], limit: number) {
  validateRecord(Array.isArray(rows) && rows.length <= limit);
  const names = new Set<string>();
  for (const row of rows) {
    validateRecord(
      !!row &&
        typeof row.name === 'string' &&
        !!row.name.trim() &&
        row.name === row.name.trim() &&
        row.name.length <= 60 &&
        !/\p{Cc}/u.test(row.name),
    );
    names.add(row.name.normalize().toLowerCase());
  }
  validateRecord(names.size === rows.length);
}

export function validateClub(
  data: Backup,
  players: Map<string, PlayerRecord>,
  matches: Map<string, MatchRecord>,
) {
  if (Object.hasOwn(data, 'rematchSeries')) {
    const series = data.rematchSeries;
    validateRecord(
      data.schemaVersion === 7 && Array.isArray(series) && series.length <= matches.size / 2,
    );
    const used = new Set<string>();
    for (const ids of series) {
      validateRecord(Array.isArray(ids) && ids.length >= 2 && ids.length <= matches.size);
      let lineup: string | undefined;
      for (const id of ids) {
        const row = matches.get(id);
        validateRecord(!!row && !used.has(id) && row.status !== 'cancelled');
        used.add(id);
        const sides = row.mode === 'teams' ? row.teamsSnapshot : row.playersSnapshot;
        const current = JSON.stringify([
          row.gameVersionId,
          row.mode,
          sides.map((side) => side.id).sort(),
        ]);
        lineup ??= current;
        validateRecord(current === lineup);
      }
    }
  }
  if (Object.hasOwn(data, 'friendGroups')) {
    const groups = data.friendGroups!;
    validateRecord(data.schemaVersion === 7);
    checkNames(groups, 128);
    validateRecord(new Set(groups.map((g) => g.id)).size === groups.length);
    for (const g of groups)
      validateRecord(
        Object.keys(g).length === 3 &&
          typeof g.id === 'string' &&
          !!g.id.trim() &&
          g.id.length <= 128 &&
          Array.isArray(g.members) &&
          g.members.length > 0 &&
          g.members.length <= 16 &&
          new Set(g.members).size === g.members.length &&
          g.members.every((id) => {
            const player = players.get(id);
            return !!player && !player.deletedAt && !player.archivedAt;
          }),
      );
  }
  if (Object.hasOwn(data, 'playTables')) {
    const rows = data.playTables!;
    validateRecord(data.schemaVersion === 7);
    checkNames(rows, 16);
    const seated = new Set<string>();
    for (const row of rows) {
      const match = matches.get(row.matchId);
      validateRecord(Object.keys(row).length === 2 && !!match);
      for (const player of match.playersSnapshot) {
        validateRecord(!seated.has(player.id));
        seated.add(player.id);
      }
    }
  }
}
