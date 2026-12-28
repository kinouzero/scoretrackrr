import type { MatchRecord } from './records';

// Always use the names saved at match creation, including for deleted profiles.
export function participantName(match: MatchRecord, id: string) {
  return (
    match.teamsSnapshot.find((team) => team.id === id)?.name ??
    match.playersSnapshot.find((player) => player.id === id)?.displayName ??
    id
  );
}

export function matchParticipants(match: MatchRecord) {
  const grouped = new Set(match.teamsSnapshot.flatMap((team) => team.playerIds));
  return [
    ...match.teamsSnapshot.map((team) => team.name),
    ...match.playersSnapshot
      .filter((player) => !grouped.has(player.id))
      .map((player) => player.displayName),
  ].join(' · ');
}
