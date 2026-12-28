import { LocalStatistics } from '#lib/domain/statistics';
import { matchResult, type MatchResult } from '#lib/domain/dashboard';
import type { HistoryFilters, HistoryCursor } from '#lib/domain/history';
import type { MatchJournal } from './journal';

async function* finishedMatches(
  journal: MatchJournal,
  filters: HistoryFilters,
  signal?: AbortSignal,
) {
  let cursor: HistoryCursor | undefined;
  do {
    if (signal?.aborted) throw new Error('STATS_CANCELLED');
    const page = await journal.finishedPage(filters, cursor);
    for (const { match, projection } of page.items) {
      if (signal?.aborted) throw new Error('STATS_CANCELLED');
      if (projection.status === 'finished')
        yield {
          match,
          totals: projection.totals,
          winners: projection.winnerIds ?? (projection.winnerId ? [projection.winnerId] : []),
        };
    }
    cursor = page.hasMore ? page.nextCursor : undefined;
  } while (cursor);
}

export async function dashboardResults(journal: MatchJournal, signal?: AbortSignal) {
  const results: MatchResult[] = [];
  for await (const { match, winners, totals } of finishedMatches(journal, {}, signal)) {
    results.push(matchResult(match, winners, totals));
  }
  return results.sort((a, b) => b.date.localeCompare(a.date));
}

export async function calculateStatistics(
  journal: MatchJournal,
  filters: HistoryFilters,
  options: { signal?: AbortSignal; onProgress?: (processed: number) => void } = {},
) {
  const statistics = new LocalStatistics();
  let processed = 0;
  for await (const { match, totals, winners } of finishedMatches(
    journal,
    filters,
    options.signal,
  )) {
    statistics.add(match, totals, winners);
    processed++;
    options.onProgress?.(processed);
  }
  return { ...statistics.result(), processed };
}
