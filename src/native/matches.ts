import { formByParticipant, partnerships, strongest } from './performance';
import { audienceScore } from './audience';
import { celebration, scorecard } from './board';
import { remoteRules } from './remote';
import { partyView } from './party';
import { dealer } from './cards';
import { translate } from '#lib/i18n/index';
import { matchOptions } from '#lib/application/match-options';
import { matchResult, standings, type MatchResult, type Scope } from '#lib/domain/dashboard';
import { journalEntryLabel } from '#lib/application/journal-labels';
import { gameCatalog, catalogGameId } from '#lib/domain/games/catalog';
import { createGame, matchEngineConfig } from '#lib/domain/games/engine';
import { activeSeconds } from './playing-time';
import type { JournalView } from '#lib/domain/journal';
import type { MatchRecord, PlayerRecord, ScoreEventRecord, TeamRecord } from '#lib/domain/records';
import { validateRecord } from '#lib/storage/errors';
import { pendingFor, tables, type Library } from './library';
import type { TimesUpState } from '#lib/domain/games/times-up';
import { cardsHint, controls } from './games';
import { correctionForms, recorded } from './corrections';
import type { Lang } from './types';
import {
  journal,
  projection,
  rematchRoster,
  rosterIndex,
  scoreLine,
  sides,
  undoTarget,
} from './match-actions';

export {
  append,
  create,
  journal,
  preview,
  projection,
  rematch,
  removeMatch,
  resume,
  sides,
  undo,
  unlinkSeries,
} from './match-actions';

function seriesScore(lib: Library, match: MatchRecord, ids?: readonly string[]) {
  if (!ids) return;
  // Rebuild wins from the current projections so a correction or deletion also revises the series.
  const included = new Set(ids);
  const wins = new Map<string, number>();
  let draws = 0,
    played = 0;
  for (const row of tables(lib).matches) {
    if (row.status !== 'finished' || !included.has(row.id)) continue;
    played++;
    const winners = projection(lib, row).winnerIds ?? [];
    if (winners.length !== 1) draws++;
    else {
      const winner = winners[0]!;
      wins.set(winner, (wins.get(winner) ?? 0) + 1);
    }
  }
  return {
    played,
    draws,
    standings: sides(match)
      .map((side) => ({ ...side, wins: wins.get(side.id) ?? 0 }))
      .sort((a, b) => b.wins - a.wins),
  };
}

const names: Record<string, string> = {
  petanque: 'Pétanque',
  rummy: 'Rummy',
  dominoes: 'Dominoes',
  'ticket-to-ride': 'Ticket to Ride',
  'american-pool': 'American pool',
  'english-pool': 'English pool',
  '6-qui-prend': '6 nimmt!',
  clever: 'That’s Pretty Clever!',
};
export function gameName(id: string, lang: Lang) {
  const name = gameCatalog.find((g) => g.id === id)?.name;
  return lang === 'en' ? (names[id] ?? name ?? id) : (name ?? id);
}
function title(m: MatchRecord, lang: Lang) {
  const key = catalogGameId(m.rulesSnapshot);
  const rules = m.rulesSnapshot.definition;
  if (key === 'darts') return 'X01 · ' + String(rules.start);
  if (key === '5000-10000' && rules.target) return String(rules.target);
  return gameName(key, lang);
}
export function summary(
  lib: Library,
  m: MatchRecord,
  lang: Lang,
  current?: ReturnType<typeof rosterIndex>,
) {
  const { totals, winnerIds } = projection(lib, m);
  // The darts heading already identifies the game and, for X01, the starting score.
  const suspense = m.settingsSnapshot.suspense === true;
  const concealed = suspense && m.status !== 'finished';
  const tags = matchOptions(m)
    .filter(({ key }) => key !== 'x01' && key !== 'cricket')
    .map(({ key, values }) => translate('matchOptions.' + key, values, lang));
  const roster = sides(m);
  return {
    id: m.id,
    gameId: catalogGameId(m.rulesSnapshot),
    name: title(m, lang),
    status: m.status,
    updatedAt: m.updatedAt,
    draftRevision:
      m.status === 'paused' || m.status === 'in_progress'
        ? revisions(m, journal(lib, m)).draftRevision
        : undefined,
    rematchIssue:
      m.status === 'finished' && !rematchRoster(current ?? rosterIndex(lib), m)
        ? translate('native.rematchRosterChanged', {}, lang)
        : undefined,
    playerNames: m.playersSnapshot.map((player) => player.displayName).join(' '),
    participants: roster.map((s) => s.name).join(' · '),
    tags,
    options: tags.join(' · '),
    suspense: suspense || undefined,
    summary: concealed ? translate('native.hiddenTotals', {}, lang) : scoreLine(roster, totals),
    winnerNames:
      m.status === 'finished'
        ? roster.filter((s) => winnerIds?.includes(s.id)).map((s) => s.name)
        : undefined,
    liveDeadline:
      m.status === 'in_progress' && m.rulesSnapshot.gameId === 'times-up'
        ? ((journal(lib, m).state as TimesUpState).deadline ?? undefined)
        : undefined,
    liveScores:
      !concealed && m.status === 'in_progress'
        ? roster.map((side) => totals[side.id] ?? 0)
        : undefined,
  };
}
// A translated label or a row count cannot distinguish two edits of the same turn.
export function revisions(m: MatchRecord, { audit }: JournalView, waiting = false) {
  const eventId = audit.at(-1)?.event.id ?? m.id;
  // A handoff changes which actions are valid without appending a scoring event.
  const revision = waiting ? 'waiting:' + eventId : eventId;
  // A paused or backgrounded form still belongs to the same turn after resuming.
  let draftRevision = m.id;
  for (let i = audit.length - 1; i >= 0; i--) {
    const { action, event } = audit[i]!;
    if (action.type === 'pause' || action.type === 'resume') continue;
    if (
      m.rulesSnapshot.gameId === 'times-up' &&
      action.type === 'record' &&
      (action.values.kind === 0 || action.values.kind === 1)
    )
      continue;
    draftRevision = event.id;
    break;
  }
  if (m.rulesSnapshot.gameId === 'times-up') {
    // Starting or pausing the clock does not change whose cards are being counted.
    for (let i = audit.length - 1; i >= 0; i--) {
      const { action, event } = audit[i]!;
      if (action.type === 'record' && (action.values.kind === 0 || action.values.kind === 1))
        continue;
      return { revision, entryRevision: event.id, draftRevision };
    }
  }
  return { revision, entryRevision: revision, draftRevision };
}

const HISTORY_PAGE_SIZE = 10;

function historyEntry(m: MatchRecord, view: JournalView) {
  const edit = correctionForms(m, view);
  return (entry: JournalView['audit'][number]) => ({
    sequence: entry.event.sequence,
    kind: entry.action.type,
    timestamp: entry.event.timestamp,
    superseded: entry.supersededBy !== undefined,
    label: journalEntryLabel(m, entry),
    correction: edit(entry)?.fields,
  });
}

// Corrections replace a slot in place. Its latest revision need not be adjacent
// to the other throws, or even on the first page of history.
function dartCorrections(
  m: MatchRecord,
  view: JournalView,
  firstPage: ReturnType<typeof historyPage>,
  revisions?: string[],
) {
  if (!revisions?.length || m.status !== 'in_progress') return;
  let olderEntry: ReturnType<typeof historyEntry> | undefined;
  return revisions.map((id) => {
    let index = view.audit.length - 1;
    while (index >= 0 && view.audit[index]!.event.id !== id) index--;
    const visible = firstPage.entries[view.audit.length - 1 - index];
    if (visible) return visible;
    const current = view.audit[index];
    validateRecord(!!current);
    olderEntry ??= historyEntry(m, view);
    return olderEntry(current);
  });
}

export function historyPage(m: MatchRecord, view: JournalView, page: number) {
  const { audit } = view;
  const total = audit.length;
  const pages = Math.max(1, Math.ceil(total / HISTORY_PAGE_SIZE));
  validateRecord(Number.isSafeInteger(page) && page >= 0 && page < pages);
  const end = total - page * HISTORY_PAGE_SIZE;
  const entries = audit
    .slice(Math.max(0, end - HISTORY_PAGE_SIZE), end)
    .reverse()
    .map(historyEntry(m, view));
  return { page, pages, total, entries };
}

function matchReaction(
  m: MatchRecord,
  view: JournalView,
): 'bust' | 'maximum' | 'victory' | undefined {
  if (m.status === 'finished')
    return view.projection.winnerIds?.length === 1 ? 'victory' : undefined;
  if (m.status !== 'in_progress' || m.rulesSnapshot.definition.engine !== 'x01') return;
  // An undo or a lifecycle event can expose an earlier visit without scoring it again.
  const visit = scorecard(m, view).completedVisit;
  if (!visit || visit.revisionId !== view.audit.at(-1)!.event.id) return;
  if (visit.bust) return 'bust';
  if (visit.value === 180) return 'maximum';
}

const ranks = new WeakMap<MatchRecord, ReadonlyMap<string, number>>();
export function places(lib: Library, m: MatchRecord, ordered?: ScoreEventRecord[]) {
  let answer = ranks.get(m);
  if (!answer) {
    const game = createGame(m.rulesSnapshot, m.settingsSnapshot.dartsMatch);
    const config = game.validateConfig(matchEngineConfig(m));
    const view = game.getView(journal(lib, m, ordered).state, config);
    answer = new Map(view.ranking.map((r) => [r.ownerId, r.rank]));
    ranks.set(m, answer);
  }
  return answer;
}

function isScoreEntry(gameId: string, entry: JournalView['audit'][number]) {
  const values = recorded(entry.action)?.values;
  if (!values || values.nextRound || values.nextLeg) return false;
  return gameId !== 'times-up' || values.points !== undefined;
}

function scoreCount(gameId: string, audit: JournalView['audit']) {
  let count = 0;
  for (const entry of audit) {
    if (!entry.supersededBy && isScoreEntry(gameId, entry)) count++;
  }
  return count;
}

function matchCard(
  lib: Library,
  m: MatchRecord,
  view: JournalView,
  lang: Lang,
  checkoutPage: number,
  row: ReturnType<typeof summary>,
) {
  const known = gameCatalog.some((g) => g.id === catalogGameId(m.rulesSnapshot));
  const ongoing = m.status === 'in_progress';
  const pendingOwner = ongoing ? pendingFor(lib, m.id)?.owner : undefined;
  const target = Number(m.settingsSnapshot.target ?? m.rulesSnapshot.definition.target);
  const display: ReturnType<typeof controls> = known
    ? controls(m, view, lang, checkoutPage, pendingOwner)
    : { round: '', actions: [], hint: '' };
  // Keep the seat order for turns, grids and corrections. Only result views sort by rank.
  const finalRanks = m.status === 'finished' ? places(lib, m) : undefined;
  const hidden = row.suspense && m.status !== 'finished';
  const people = new Map(m.playersSnapshot.map((player) => [player.id, player]));
  const players = sides(m).map(({ id, name }) => {
    const person = people.get(id);
    const team = m.teamsSnapshot.find((t) => t.id === id);
    return {
      ...display.metadata?.[id],
      rank: finalRanks?.get(id),
      winner: !!view.projection.winnerIds?.includes(id),
      color: person?.color ?? team?.color,
      memberNames: team?.playerIds
        .map((playerId) => people.get(playerId)?.displayName)
        .filter((name) => name !== undefined),
      photo: person?.avatarImage,
      avatar: person?.avatar,
      grid: display.grid?.[id],
      progress:
        !hidden && target > 0
          ? Math.max(0, Math.min(1, view.projection.totals[id]! / target))
          : undefined,
      id,
      name,
      score: hidden ? '—' : String(view.projection.totals[id]),
      active: ongoing && display.active === id,
      detail: hidden
        ? ''
        : [view.projection.winnerIds?.includes(id) ? '🏆' : '', display.details?.[id]]
            .filter(Boolean)
            .join(' '),
    };
  });
  // Pause, resume, undo and a long history must not hide the last effective score.
  let lastScore;
  if (ongoing && !hidden) {
    for (let i = view.audit.length - 1; i >= 0; i--) {
      const entry = view.audit[i]!;
      if (!entry.supersededBy && isScoreEntry(m.rulesSnapshot.gameId, entry)) {
        lastScore = journalEntryLabel(m, entry);
        break;
      }
    }
  }
  const party = partyView(lib, m, view);
  const latest = view.audit.at(-1);
  const history = historyPage(m, view, 0);
  return {
    ...row,
    ...revisions(m, view, !!pendingOwner),
    lastScore,
    reaction: matchReaction(m, view),
    celebration: celebration(m, view),
    party,
    remote: party ? remoteRules(m, { actions: [] }) : remoteRules(m, display),
    dealer: dealer(m, view.state),
    canUndo: undoTarget(m, view) !== undefined,
    latestIsScore: latest?.action.type === 'record' && isScoreEntry(m.rulesSnapshot.gameId, latest),
    history,
    highlights:
      m.status === 'finished'
        ? {
            seconds: activeSeconds(
              lib,
              m,
              view.audit.map((row) => row.event),
            ),
            entries: scoreCount(m.rulesSnapshot.gameId, view.audit),
          }
        : undefined,
    categories: display.categories ?? [],
    bestCheckout: display.bestCheckout,
    checkouts: display.checkouts ?? [],
    checkoutPage: display.checkoutPage ?? 0,
    checkoutTotal: display.checkoutTotal ?? 0,
    dartsThrown: display.dartsThrown ?? [],
    dartCorrections: dartCorrections(m, view, history, display.dartRevisions),
    lastThrower: display.lastThrower,
    visit: display.visit,
    seconds: display.seconds,
    duration: display.duration,
    round: display.round,
    pendingOwner,
    waitForButton: pendingOwner ? translate('granboard.waitForButton', {}, lang) : undefined,
    players,
    hint: party ? cardsHint(lang, party.remaining, display.seconds === 0) : display.hint,
    actions: ongoing ? display.actions : [],
    timer: ongoing ? display.timer : undefined,
    deadline:
      ongoing && m.rulesSnapshot.gameId === 'times-up'
        ? ((view.state as TimesUpState).deadline ?? undefined)
        : undefined,
  };
}

export type MatchCard = ReturnType<typeof matchCard>;

function presentMatch(lib: Library, m: MatchRecord, lang: Lang, checkoutPage = 0) {
  const view = journal(lib, m);
  const row = summary(lib, m, lang);
  const card = matchCard(lib, m, view, lang, checkoutPage, row);
  const series = lib.data.rematchSeries?.find((group) => group.includes(m.id));
  return {
    updatedMatch: series ? { ...row, seriesId: series[0] } : row,
    match: {
      ...card,
      series: seriesScore(lib, m, series),
      audience: row.suspense ? undefined : audienceScore(card, m, view.state, lang),
    },
  };
}

export function detail(lib: Library, m: MatchRecord, lang: Lang, checkoutPage = 0) {
  return presentMatch(lib, m, lang, checkoutPage).match;
}

function rankings(
  results: MatchResult[],
  lineups: Map<MatchResult, MatchRecord['teamsSnapshot']>,
  scores?: Map<MatchResult, Readonly<Record<string, number>>>,
) {
  const pairs = partnerships(results, lineups);
  const rows = (scope: Scope) => {
    const { forms, rivals } = formByParticipant(results, scope, scores);
    return standings(results, scope).map((row) => {
      const { recent, current, best, bestPoints } = forms.get(row.id)!;
      const wins = (items: string[]) => items.filter((s) => s === 'wins').length;
      const trend =
        recent.length === 10 ? 20 * (wins(recent.slice(0, 5)) - wins(recent.slice(5))) : undefined;
      const opponents = row.opponents.map((opponent) => ({
        ...opponent,
        recent: rivals.get(row.id)?.get(opponent.id),
      }));
      const rival = strongest(opponents, (entry) => entry.losses);
      const partner =
        scope === 'players'
          ? strongest(pairs.get(row.id)?.values() ?? [], (entry) => entry.wins)
          : undefined;
      return {
        ...row,
        opponents,
        recent,
        form: { current, best, trend, bestPoints, rival, partner },
      };
    });
  };
  return { stats: rows('players'), teamStats: rows('teams') };
}
function stats(lib: Library, lang: Lang, completed: MatchRecord[]) {
  const scores = new Map<MatchResult, Readonly<Record<string, number>>>();
  const lineups = new Map<MatchResult, MatchRecord['teamsSnapshot']>();
  const results = completed.map((m) => {
    const { winnerIds, totals } = projection(lib, m);
    const result = matchResult(m, winnerIds ?? [], totals);
    result.gameName = gameName(result.gameId, lang);
    lineups.set(result, m.teamsSnapshot);
    scores.set(result, totals);
    return result;
  });
  const buckets = new Map<string, MatchResult[]>();
  for (const result of results) {
    const group = buckets.get(result.gameId) ?? [];
    group.push(result);
    buckets.set(result.gameId, group);
  }
  const byGame = Object.fromEntries(
    [...buckets].map(([id, group]) => [id, rankings(group, lineups, scores)]),
  );
  // With a single game, the opponents, streaks and partnerships are identical.
  // Personal point records still belong only to the per-game table.
  if (buckets.size === 1) {
    const only = byGame[results[0]!.gameId]!;
    const overall = (rows: typeof only.stats) =>
      rows.map((row) =>
        row.form.bestPoints === undefined
          ? row
          : { ...row, form: { ...row.form, bestPoints: undefined } },
      );
    return { stats: overall(only.stats), teamStats: overall(only.teamStats), results, byGame };
  }
  return { ...rankings(results, lineups), results, byGame };
}

function newestFirst(a: MatchRecord, b: MatchRecord) {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? -1 : 1;
  // Switching games pauses one and starts the other in the same transaction.
  return Number(b.status === 'in_progress') - Number(a.status === 'in_progress');
}

// Count the rows ahead of this match without sorting or rendering the other tables.
// A tied timestamp retains insertion order, just like the full list’s stable sort.
export function livePatch(lib: Library, match: MatchRecord, lang: Lang) {
  let position = 0;
  let before = true;
  for (const other of tables(lib).matches) {
    if (other === match) {
      before = false;
      continue;
    }
    const order = newestFirst(other, match);
    if (order < 0 || (order === 0 && before)) position++;
  }
  return { position, ...presentMatch(lib, match, lang) };
}

export function libraryOverview(lib: Library, lang: Lang) {
  const { players, teams, games, matches } = tables(lib);
  const visible = (item: PlayerRecord | TeamRecord) => !item.deletedAt && !item.archivedAt;
  let latest: MatchRecord | undefined;
  for (const match of matches) {
    if (!latest || newestFirst(match, latest) < 0) latest = match;
  }
  return {
    players: players.filter(visible).length,
    teams: teams.filter(visible).length,
    matches: matches.length,
    favorites: games.filter((game) => game.favorite).length,
    latest: latest && { name: title(latest, lang), updatedAt: latest.updatedAt },
  };
}

// Records are replaced on every edit and reload. Key by object identity, never just ID or version.
export function createMatchList() {
  let roster: ReturnType<typeof rosterIndex> | undefined;
  let summaries = new WeakMap<MatchRecord, { lang: Lang; value: ReturnType<typeof summary> }>();
  let last: { lang: Lang; completed: MatchRecord[]; stats: ReturnType<typeof stats> } | undefined;
  return (lib: Library, lang: Lang) => {
    // A profile edit can change rematch eligibility without changing the saved match.
    const { players, teams } = tables(lib);
    if (
      !roster ||
      roster.players.size !== players.length ||
      roster.teams.size !== teams.length ||
      players.some((p) => roster?.players.get(p.id) !== p) ||
      teams.some((t) => roster?.teams.get(t.id) !== t)
    ) {
      roster = rosterIndex(lib);
      summaries = new WeakMap();
    }
    const ordered = [...tables(lib).matches].sort(newestFirst);
    // Series membership can change without editing the original match.
    const series = new Map<string, string>();
    for (const group of lib.data.rematchSeries ?? []) {
      for (const id of group) series.set(id, group[0]!);
    }
    const matches = ordered.map((m) => {
      let row = summaries.get(m);
      if (row?.lang !== lang) {
        row = { lang, value: summary(lib, m, lang, roster) };
        summaries.set(m, row);
      }
      const seriesId = series.get(m.id);
      return seriesId ? { ...row.value, seriesId } : row.value;
    });
    const quick: Record<string, MatchRecord> = {};
    for (const m of ordered) {
      const game = catalogGameId(m.rulesSnapshot);
      if (quick[game] || (m.status !== 'finished' && m.status !== 'paused')) continue;
      const lineup = rematchRoster(roster, m);
      if (lineup)
        quick[game] = { ...m, playersSnapshot: lineup.players, teamsSnapshot: lineup.teams };
    }
    const completed = ordered.filter((m) => m.status === 'finished');
    if (
      !last ||
      last.lang !== lang ||
      completed.length !== last.completed.length ||
      completed.some((m, i) => m !== last?.completed[i])
    )
      last = { lang, completed, stats: stats(lib, lang, completed) };
    return { matches, quick, ...last.stats };
  };
}
