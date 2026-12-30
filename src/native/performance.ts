import type { MatchResult, Scope } from '#lib/domain/dashboard';

import { isScoreSheet, scoreSheetSpec } from '#lib/domain/games/score-sheets';

export function lowerScoresWin(gameId: string) {
  return (
    gameId === '6-qui-prend' || (isScoreSheet(gameId) && scoreSheetSpec(gameId).lowest === true)
  );
}

type Score = Readonly<Record<string, number>>;
type Form = {
  recent: string[];
  current: number;
  best: number;
  run: number;
  played: number;
  bestPoints?: number;
};
const empty = (): Form => ({ recent: [], current: 0, best: 0, run: 0, played: 0 });

// Newest first. A draw stops a winning streak. Compare points only within one game.
export function formByParticipant(
  results: MatchResult[],
  scope: Scope,
  scores?: Map<MatchResult, Score>,
) {
  const forms = new Map<string, Form>();
  const rivals = new Map<string, Map<string, string[]>>();
  for (const result of results) {
    const entries = result[scope];
    const duel =
      entries.length === 2 && result.mode === (scope === 'teams' ? 'teams' : 'individual');
    for (const [index, entry] of entries.entries()) {
      const row = forms.get(entry.id) ?? empty();
      if (row.current === row.played && entry.outcome === 'wins') row.current++;
      row.played++;
      row.run = entry.outcome === 'wins' ? row.run + 1 : 0;
      row.best = Math.max(row.best, row.run);
      if (row.recent.length < 10) row.recent.push(entry.outcome);
      const points = scores?.get(result)?.[entry.id];
      if (points !== undefined && !['darts', '421'].includes(result.gameId)) {
        const lower = lowerScoresWin(result.gameId);
        if (
          row.bestPoints === undefined ||
          (lower ? points < row.bestPoints : points > row.bestPoints)
        )
          row.bestPoints = points;
      }
      forms.set(entry.id, row);
      if (duel) {
        const own = rivals.get(entry.id) ?? new Map<string, string[]>(),
          other = entries[1 - index]!.id;
        const recent = own.get(other) ?? [];
        if (recent.length < 5) recent.push(entry.outcome);
        own.set(other, recent);
        rivals.set(entry.id, own);
      }
    }
  }
  return { forms, rivals };
}

type Partner = { id: string; name: string; played: number; wins: number };

// Use the lineup at match time. A renamed or edited team is still the same player pairing.
export function partnerships(
  results: MatchResult[],
  lineups: Map<MatchResult, readonly { id: string; playerIds: readonly string[] }[]>,
) {
  const partners = new Map<string, Map<string, Partner>>();
  for (const result of results) {
    if (result.mode !== 'teams') continue;
    const people = new Map(result.players.map((p) => [p.id, p.name]));
    for (const team of lineups.get(result)!) {
      const side = result.teams.find((t) => t.id === team.id);
      if (!side) continue;
      const ids = team.playerIds.filter((id) => people.has(id));
      for (const id of ids) {
        const teammates = partners.get(id) ?? new Map<string, Partner>();
        for (const other of ids) {
          if (other === id) continue;
          const pair = teammates.get(other) ?? {
            id: other,
            name: people.get(other)!,
            played: 0,
            wins: 0,
          };
          pair.played++;
          if (side.outcome === 'wins') pair.wins++;
          teammates.set(other, pair);
        }
        partners.set(id, teammates);
      }
    }
  }
  return partners;
}

// Prefer more decisive results, then the better rate. Preserve the existing order on ties.
export function strongest<T extends { name: string; played: number }>(
  rows: Iterable<T>,
  count: (row: T) => number,
) {
  let best: T | undefined;
  for (const row of rows) {
    const n = count(row);
    if (n && (!best || n > count(best) || (n === count(best) && row.played < best.played)))
      best = row;
  }
  return best && { name: best.name, count: count(best), played: best.played };
}
