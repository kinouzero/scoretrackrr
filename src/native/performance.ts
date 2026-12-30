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
