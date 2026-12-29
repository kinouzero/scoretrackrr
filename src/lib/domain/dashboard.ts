import { catalogGameId } from './games/catalog';
import { historyGameName } from './history';
import type { MatchRecord } from './records';

export type Scope = 'players' | 'teams';
type Outcome = 'wins' | 'losses' | 'draws';
type Entry = { id: string; name: string; outcome: Outcome };
export interface MatchResult {
  mode: MatchRecord['mode'];
  gameId: string;
  gameName: string;
  date: string;
  players: Entry[];
  teams: Entry[];
}

// Keep only the fields needed for filtering, never the photos or event log.
export function matchResult(
  match: MatchRecord,
  winners: readonly string[],
  totals?: Readonly<Record<string, number>>,
): MatchResult {
  const outcome = (id: string): Outcome => {
    if (!winners.length) return 'draws';
    if (!winners.includes(id)) return 'losses';
    return winners.length === 1 ? 'wins' : 'draws';
  };
  const membership = new Map<string, string>();
  const teams: Entry[] = [];
  if (match.mode !== 'individual') {
    for (const team of match.teamsSnapshot) {
      // Only sides that scored in this match can represent their members.
      if (totals && !Object.hasOwn(totals, team.id)) continue;
      for (const id of team.playerIds) membership.set(id, team.id);
      teams.push({ id: team.id, name: team.name, outcome: outcome(team.id) });
    }
  }
  const players = match.playersSnapshot.map((player) => ({
    id: player.id,
    name: player.displayName,
    outcome: outcome(membership.get(player.id) ?? player.id),
  }));
  return {
    mode: match.mode,
    gameId: catalogGameId(match.rulesSnapshot),
    gameName: historyGameName(match),
    date: match.updatedAt,
    teams,
    players,
  };
}

export interface RecordRow {
  id: string;
  name: string;
  played: number;
  wins: number;
  losses: number;
  draws: number;
}
function count(rows: Map<string, RecordRow>, entry: Entry) {
  const row = rows.get(entry.id) ?? {
    id: entry.id,
    name: entry.name,
    played: 0,
    wins: 0,
    losses: 0,
    draws: 0,
  };
  row.played++;
  row[entry.outcome]++;
  rows.set(entry.id, row);
}

function monthIndex(date: Date) {
  return date.getFullYear() * 12 + date.getMonth();
}

function byVolume(a: { played: number; name: string }, b: { played: number; name: string }) {
  return b.played - a.played || a.name.localeCompare(b.name);
}

// Results arrive newest first. The most recent saved name represents each identity.
export function dashboard(
  results: readonly MatchResult[],
  scope: Scope,
  gameId = '',
  selectedId = '',
  today = new Date(),
) {
  const ranking = new Map<string, RecordRow>();
  const summary = activity(results, scope, gameId, selectedId, today, ranking);
  return {
    ...summary,
    selected: ranking.get(selectedId),
    ranking: [...ranking.values()].sort(
      (a, b) => b.wins - a.wins || a.losses - b.losses || byVolume(a, b),
    ),
  };
}

// The filtered standings already exist when someone opens a participant's details.
export function participantActivity(
  results: readonly MatchResult[],
  scope: Scope,
  gameId: string,
  selectedId: string,
  today = new Date(),
) {
  return activity(results, scope, gameId, selectedId, today);
}

function activity(
  results: readonly MatchResult[],
  scope: Scope,
  gameId: string,
  selectedId: string,
  today: Date,
  ranking?: Map<string, RecordRow>,
) {
  const opponents = new Map<string, RecordRow>();
  const games = new Map<string, { id: string; name: string; played: number; wins: number }>();
  const months = Array.from({ length: 6 }, (_, i) => ({
    date: new Date(today.getFullYear(), today.getMonth() - 5 + i, 1),
    played: 0,
  }));
  const start = monthIndex(months[0]!.date);
  const recent: Outcome[] = [];
  let played = 0;
  for (const match of results) {
    if (gameId && match.gameId !== gameId) continue;
    const entries = match[scope];
    if (!entries.length) continue;
    if (ranking) for (const entry of entries) count(ranking, entry);
    const selected = selectedId ? entries.find((entry) => entry.id === selectedId) : undefined;
    if (selectedId && !selected) continue;
    played++;
    const month = months[monthIndex(new Date(match.date)) - start];
    if (month) month.played++;
    const game = games.get(match.gameId) ?? {
      id: match.gameId,
      name: match.gameName,
      played: 0,
      wins: 0,
    };
    game.played++;
    if (selected?.outcome === 'wins') game.wins++;
    games.set(game.id, game);
    if (!selected) continue;
    if (recent.length < 10) recent.push(selected.outcome);
    // A duel requires exactly two opposing sides. Never compare teammates or infer places.
    if (entries.length === 2 && match.mode === (scope === 'teams' ? 'teams' : 'individual')) {
      const opponent = entries.find((entry) => entry.id !== selectedId)!;
      count(opponents, { ...opponent, outcome: selected.outcome });
    }
  }
  return {
    played,
    months,
    recent: recent.reverse(),
    opponents: [...opponents.values()].sort(byVolume),
    games: [...games.values()].sort(byVolume),
  };
}

// Compute every head-to-head table in one pass for the native stats screen.
// An individual duel never counts a teammate or an opponent in a group game.
export function standings(results: readonly MatchResult[], scope: Scope) {
  const all = new Map<string, RecordRow>();
  const duels = new Map<string, Map<string, RecordRow>>();
  for (const match of results) {
    const entries = match[scope];
    for (const entry of entries) count(all, entry);
    if (entries.length !== 2 || match.mode !== (scope === 'teams' ? 'teams' : 'individual'))
      continue;
    for (const [index, entry] of entries.entries()) {
      const opponents = duels.get(entry.id) ?? new Map<string, RecordRow>();
      const opponent = entries[1 - index]!;
      count(opponents, { ...opponent, outcome: entry.outcome });
      duels.set(entry.id, opponents);
    }
  }
  return [...all.values()]
    .sort((a, b) => b.wins - a.wins || a.losses - b.losses || byVolume(a, b))
    .map((row) => ({
      ...row,
      opponents: [...(duels.get(row.id)?.values() ?? [])].sort(byVolume),
    }));
}
