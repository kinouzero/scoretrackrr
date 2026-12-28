import type { MatchRecord } from './records';
import type { AuditEntry } from './journal';
import { dartsScorecard } from './games/darts-stats';
import { scoreSlots } from './score-slots';

export function teamPlayerAt(match: MatchRecord, ownerId: string, turn: number) {
  const members = match.teamsSnapshot.find((team) => team.id === ownerId)?.playerIds;
  if (!members?.length) return;
  const playerId = members[turn % members.length];
  return match.playersSnapshot.find((player) => player.id === playerId);
}

// Count completed visits across legs, including busts and excluding undone commands.
export function activeTeamPlayer(
  match: MatchRecord,
  audit: readonly AuditEntry[],
  ownerId: string,
) {
  const family = match.rulesSnapshot.gameId;
  if (!match.teamsSnapshot.length || !['times-up', 'molkky', 'darts'].includes(family)) return;
  const completed =
    family === 'darts'
      ? (dartsScorecard(match, audit).stats.find((side) => side.id === ownerId)?.visits ?? 0)
      : scoreSlots(audit).filter(
          ({ command }) =>
            command?.ownerId === ownerId && (family === 'molkky' || command.values.kind === 2),
        ).length;
  return teamPlayerAt(match, ownerId, completed);
}
