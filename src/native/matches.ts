import { formByParticipant } from './performance';
import { audienceScore } from './audience';
import { remoteRules } from './remote';
import { partyView } from './party';
import { dealer } from './cards';
import { translate } from '#lib/i18n/index';
import { matchOptions } from '#lib/application/match-options';
import { matchResult, standings, type MatchResult, type Scope } from '#lib/domain/dashboard';
import { journalEntryLabel } from '#lib/application/journal-labels';
import { gameCatalog, catalogGameId } from '#lib/domain/games/catalog';
import { matchEngineConfig } from '#lib/domain/games/engine';
import { rematchOrder } from '#lib/domain/rematch';
import { scoreSlots } from '#lib/domain/score-slots';
import { replayJournal, type JournalAction, type JournalView } from '#lib/domain/journal';
import type {
  JsonObject,
  MatchRecord,
  PlayerRecord,
  PlayerSnapshot,
  ScoreEventRecord,
  TeamRecord,
  TeamSnapshot,
} from '#lib/domain/records';
import { validateRecord } from '#lib/storage/errors';
import { openTable, parallel, unlinkTable } from './club';
import { find, newId, pendingFor, save, tables, teamMembers, type Library } from './library';
import { timerClock, timerTimestamp, type TimesUpState } from '#lib/domain/games/times-up';
import { cardsHint, commands, controls, gameOptions, setup } from './games';
import { correctionForms } from './corrections';
import type { Lang, Values } from './types';

const cache = new WeakMap<MatchRecord, JournalView>();
export function journal(lib: Library, m: MatchRecord, ordered?: ScoreEventRecord[]) {
  let view = cache.get(m);
  if (!view) {
    const events =
      ordered ??
      tables(lib)
        .scoreEvents.filter((e) => e.matchId === m.id)
        .sort((a, b) => a.sequence - b.sequence);
    view = lib.replay.open(m, events).view;
    cache.set(m, view);
  }
  return view;
}
function project(lib: Library, m: MatchRecord, actions: readonly JournalAction[]) {
  const old = journal(lib, m);
  if (
    actions[0]?.type === 'pause' &&
    m.rulesSnapshot.gameId === 'times-up' &&
    (old.state as TimesUpState).deadline != null
  ) {
    actions = [...commands(m, old, 'pauseTimer', {}), ...actions];
  }
  // Multiple events from a single submission still need distinct command IDs.
  const form = actions.length > 1 ? 'form:' + newId() + ':' : undefined;
  const events: ScoreEventRecord[] = actions.map((action, i) => ({
    id: newId(),
    matchId: m.id,
    commandId: form ? form + i : newId(),
    deviceId: old.authority.deviceId ?? lib.deviceId,
    actorPlayerId: old.authority.playerId,
    timestamp: lib.data.exportedAt,
    sequence: m.version + i + 1,
    payload: { journalVersion: 1, action } as JsonObject,
    ...('targetEventId' in action ? { supersedesId: action.targetEventId } : {}),
  }));
  validateRecord(events.length > 0);
  const next = { ...m, version: m.version + events.length, updatedAt: lib.data.exportedAt };
  // Each individual dart can extend the last verified revision. Corrections and
  // grouped submissions still replay with the full set of historical score slots.
  const history = old.audit.map(({ event }) => event);
  const view =
    events.length === 1 && !events[0]!.supersedesId
      ? lib.replay.open(m, history).append(events[0]!)
      : replayJournal(next, history.concat(events));
  next.status = view.projection.status;
  cache.set(next, view);
  if (actions[0]?.type === 'correct') {
    if (next.status === 'in_progress' && m.status !== 'in_progress')
      validateRecord(
        !tables(lib).matches.some(
          (other) => other.status === 'in_progress' && !parallel(lib, m.id, other.id),
        ),
      );
  }
  return { next, events };
}
export function append(lib: Library, m: MatchRecord, actions: readonly JournalAction[]) {
  const { next, events } = project(lib, m, actions);
  const t = tables(lib);
  // A 0.2 transfer offer is valid only for its original match version. A new
  // event cancels the offer without undoing any previously completed transfer.
  const index = t.matchAuthorities.findIndex((f) => f.matchId === m.id && f.state === 'prepared');
  if (index >= 0) {
    const { matchId, playerId, deviceId, epoch } = t.matchAuthorities[index]!;
    if (epoch === 0) t.matchAuthorities.splice(index, 1);
    else t.matchAuthorities[index] = { matchId, playerId, deviceId, epoch, state: 'active' };
  }
  t.scoreEvents.push(...events);
  save(t.matches, next);
  return next;
}
export function preview(lib: Library, m: MatchRecord, actions: readonly JournalAction[]) {
  const { next } = project(lib, m, actions);
  return { next, line: scoreLine(sides(next), journal(lib, next).projection.totals) };
}
function sameSubmission(first: ScoreEventRecord, second: ScoreEventRecord) {
  const part = /^(form:[a-z0-9-]+:)([0-9]+)$/.exec(first.commandId);
  return !!part && second.commandId === part[1]! + (Number(part[2]) + 1);
}

function undoTarget(m: MatchRecord, { audit }: JournalView) {
  if (m.status !== 'in_progress') return;
  for (let i = audit.length - 1; i >= 0; i--) {
    const entry = audit[i]!;
    if (entry.supersededBy) continue;
    if (entry.action.type === 'record' || entry.action.type === 'finish') return entry.event.id;
    // A correction can refer to an earlier turn. Only rebuild the effective
    // order when the most recent active entry is itself a correction.
    if (entry.action.type === 'correct')
      return scoreSlots(audit)
        .reverse()
        .find((slot) => slot.command)?.revisionId;
  }
}
function undoTimer(lib: Library, m: MatchRecord, targetEventId: string) {
  const { audit, state } = journal(lib, m);
  const slots = scoreSlots(audit).filter((slot) => slot.command);
  const current = slots.at(-1);
  const previous = slots.at(-2);
  const actions: JournalAction[] = [{ type: 'undo', targetEventId }];
  if (current?.revisionId !== targetEventId || previous?.command?.values.kind !== 0)
    return append(lib, m, actions);

  const { ownerId, values } = current.command!;
  const { kind, day, ms, turn } = values;
  if (kind === 2 || kind === 3) {
    // Freeze at the score/reset, not when the other team asks for a correction.
    actions.push({
      type: 'record',
      ownerId,
      values: { kind: 1, day: day!, ms: ms!, turn: turn! },
    });
  } else {
    // Two consecutive starts are invalid. Only a pause can follow a start here.
    validateRecord(kind === 1);
    const { clockAt, remainingMs } = state as TimesUpState;
    const index = audit.findIndex(({ event }) => event.id === targetEventId);
    const before = audit[index - 1];
    const paused = Date.now() - clockAt;
    if (before?.action.type === 'undo' && sameSubmission(before.event, audit[index]!.event)) {
      // The stop belongs to the previous undo. This undo targets the actual start.
      actions.push({ type: 'undo', targetEventId: previous.revisionId });
    } else if (paused > 0 && remainingMs > 0) {
      // When undoing a manual pause, move the start forward by the time spent paused.
      const start = previous.command;
      const at = timerTimestamp(start.values.day!, start.values.ms!);
      actions.push({
        type: 'correct',
        targetEventId: previous.revisionId,
        replacement: { ...start, values: { ...start.values, ...timerClock(at + paused) } },
      });
    }
  }
  return append(lib, m, actions);
}
export function undo(lib: Library, m: MatchRecord) {
  const targetEventId = undoTarget(m, journal(lib, m));
  validateRecord(!!targetEventId);
  if (m.rulesSnapshot.gameId === 'times-up') return undoTimer(lib, m, targetEventId);
  const actions: JournalAction[] = [{ type: 'undo', targetEventId }];
  const game = m.rulesSnapshot.gameId;
  if (game === '6-qui-prend' || game === 'skull-king' || game === 'darts') {
    const { audit } = journal(lib, m);
    // A correction revises an original slot without changing its submission.
    const records = audit.filter((entry) => entry.action.type === 'record');
    const slots = scoreSlots(audit);
    const end = slots.findIndex((slot) => slot.revisionId === targetEventId);
    if (end > 0) {
      const last = records[end]!.action;
      validateRecord(last.type === 'record');
      for (let i = end - 1; i >= 0; i--) {
        const { event, action } = records[i]!;
        if (
          !sameSubmission(event, records[i + 1]!.event) ||
          event.sequence + 1 !== records[i + 1]!.event.sequence ||
          !slots[i]!.command ||
          action.type !== 'record' ||
          action.values.round !== last.values.round ||
          action.values.kind !== last.values.kind ||
          (game === 'darts' &&
            (action.ownerId !== last.ownerId ||
              action.values.sector !== 0 ||
              last.values.sector !== 0))
        )
          break;
        actions.push({ type: 'undo', targetEventId: slots[i]!.revisionId });
      }
    }
  }
  return append(lib, m, actions);
}
export function removeMatch(lib: Library, m: MatchRecord) {
  unlinkTable(lib, m.id);
  const t = lib.data.tables;
  t.matches = t.matches.filter((row) => row.id !== m.id);
  for (const name of [
    'scoreEvents',
    'rounds',
    'matchPermissions',
    'matchAuthorities',
    'peerReplicas',
  ] as const)
    t[name] = t[name].filter((row) => row.matchId !== m.id);
}
function start(lib: Library, m: MatchRecord) {
  for (const other of tables(lib).matches) {
    if (other.status === 'in_progress' && other.id !== m.id && !parallel(lib, m.id, other.id))
      append(lib, other, [{ type: 'pause' }]);
  }
  return append(lib, m, [{ type: m.status === 'draft' ? 'start' : 'resume' }]);
}
export function resume(lib: Library, m: MatchRecord) {
  validateRecord(m.status === 'draft' || m.status === 'paused');
  return start(lib, m);
}
function snapshotPlayer({
  id,
  displayName,
  color,
  avatar,
  avatarImage,
}: PlayerRecord): PlayerSnapshot {
  return { id, displayName, color, avatar, avatarImage };
}

function snapshotTeam(team: TeamRecord): TeamSnapshot {
  return { id: team.id, name: team.name, color: team.color, playerIds: teamMembers(team) };
}

export function create(
  lib: Library,
  gameId: string,
  teams: boolean,
  members: string[],
  values: Values,
  tableName?: string,
) {
  const t = tables(lib);
  const at = lib.data.exportedAt;
  const options = gameOptions(gameId, 'en');
  validateRecord(
    Array.isArray(members) &&
      members.length >= options.min &&
      members.length <= options.max &&
      new Set(members).size === members.length &&
      (teams ? options.teams !== 'none' : options.teams !== 'only'),
  );
  const sides: TeamSnapshot[] = teams
    ? members.map((id) => {
        const team = find(t.teams, id);
        validateRecord(!team.deletedAt);
        return snapshotTeam(team);
      })
    : [];
  const ids = teams ? sides.flatMap((s) => s.playerIds) : members;
  validateRecord(new Set(ids).size === ids.length && ids.length <= 256);
  if (gameId === 'belote')
    validateRecord(sides.length === 2 && sides.every((t) => t.playerIds.length === 2));
  if (gameId === 'times-up')
    validateRecord(sides.every((t) => t.playerIds.length >= 2) && ids.length <= 12);
  const players = ids.map((id) => {
    const player = find(t.players, id);
    validateRecord(!player.deletedAt);
    return snapshotPlayer(player);
  });
  const { version, settings } = setup(gameId, teams, members, values, at);
  const rules = t.gameVersions.find((row) => row.id === version.id);
  if (!rules) t.gameVersions.push(version);
  else
    validateRecord(
      rules.gameId === version.gameId &&
        JSON.stringify(rules.definition) === JSON.stringify(version.definition),
    );
  const match: MatchRecord = {
    id: newId(),
    gameVersionId: version.id,
    rulesSnapshot: rules ?? version,
    settingsSnapshot: settings,
    organizerPlayerId: players[0]!.id,
    mode: teams ? 'teams' : 'individual',
    status: 'draft',
    version: 0,
    playersSnapshot: players,
    teamsSnapshot: sides,
    createdAt: at,
    updatedAt: at,
  };
  if (tableName !== undefined) openTable(lib, match, tableName);
  return start(lib, match);
}

function rosterIndex(lib: Library) {
  const { players, teams } = tables(lib);
  return {
    players: new Map(players.map((p) => [p.id, p])),
    teams: new Map(teams.map((t) => [t.id, t])),
  };
}

// Rematches keep the same people. Names, pictures and each team's internal
// playing order come from the current roster, never a deleted profile.
function rematchRoster(t: ReturnType<typeof rosterIndex>, m: MatchRecord) {
  const players: PlayerSnapshot[] = [];
  const teams: TeamSnapshot[] = [];
  for (const snapshot of m.playersSnapshot) {
    const player = t.players.get(snapshot.id);
    if (!player || player.deletedAt) return;
    players.push(snapshotPlayer(player));
  }
  for (const snapshot of m.teamsSnapshot) {
    const team = t.teams.get(snapshot.id);
    if (!team || team.deletedAt) return;
    const current = snapshotTeam(team);
    if (
      current.playerIds.length !== snapshot.playerIds.length ||
      current.playerIds.some((id) => !snapshot.playerIds.includes(id))
    )
      return;
    teams.push(current);
  }
  return { players, teams };
}

export function rematch(lib: Library, m: MatchRecord, sameOrder = false) {
  validateRecord(m.status === 'finished' || (sameOrder && m.status === 'paused'));
  const roster = rematchRoster(rosterIndex(lib), m);
  validateRecord(!!roster);
  const ids = sameOrder ? sides(m).map((side) => side.id) : rematchOrder(m, journal(lib, m));
  const first = ids[0]!;
  const at = lib.data.exportedAt;
  const settings = { ...m.settingsSnapshot };
  if (m.rulesSnapshot.gameId === 'petanque') settings.firstThrowOwnerId = first;
  settings.engineConfig = { mode: m.mode, ownerIds: [...ids] };
  if (settings.dartsMatch)
    settings.dartsMatch = { ...(settings.dartsMatch as JsonObject), firstStarterId: first };
  delete settings.dartsCorkWinnerId;
  const match: MatchRecord = {
    ...m,
    id: newId(),
    settingsSnapshot: settings,
    playersSnapshot:
      m.mode === 'individual' ? ids.map((id) => find(roster.players, id)) : roster.players,
    teamsSnapshot: m.mode === 'teams' ? ids.map((id) => find(roster.teams, id)) : roster.teams,
    status: 'draft',
    version: 0,
    createdAt: at,
    updatedAt: at,
  };
  const table = lib.data.playTables?.find((t) => t.matchId === m.id);
  if (table) {
    unlinkTable(lib, m.id);
    openTable(lib, match, table.name);
  }
  return start(lib, match);
}

export function sides(m: MatchRecord) {
  const { ownerIds } = matchEngineConfig(m) as { ownerIds: string[] };
  return ownerIds.map((id) => ({
    id,
    name: m.teamsSnapshot.find((t) => t.id === id)?.name ?? find(m.playersSnapshot, id).displayName,
  }));
}
const names: Record<string, string> = {
  petanque: 'Pétanque',
  rummy: 'Rummy',
  dominoes: 'Dominoes',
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
function scoreLine(roster: ReturnType<typeof sides>, totals: Readonly<Record<string, number>>) {
  return roster.map((s) => s.name + ' ' + totals[s.id]).join(' · ');
}
export function projection(lib: Library, m: MatchRecord) {
  return lib.restored.get(m) ?? journal(lib, m).projection;
}
export function summary(
  lib: Library,
  m: MatchRecord,
  lang: Lang,
  current?: ReturnType<typeof rosterIndex>,
) {
  const { totals } = projection(lib, m);
  // The darts heading already identifies the game and, for X01, the starting score.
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
    rematchIssue:
      m.status === 'finished' && !rematchRoster(current ?? rosterIndex(lib), m)
        ? translate('native.rematchRosterChanged', {}, lang)
        : undefined,
    playerNames: m.playersSnapshot.map((player) => player.displayName).join(' '),
    participants: roster.map((s) => s.name).join(' · '),
    tags,
    options: tags.join(' · '),
    summary: scoreLine(roster, totals),
    liveDeadline:
      m.status === 'in_progress' && m.rulesSnapshot.gameId === 'times-up'
        ? ((journal(lib, m).state as TimesUpState).deadline ?? undefined)
        : undefined,
    liveScores: m.status === 'in_progress' ? roster.map((side) => totals[side.id] ?? 0) : undefined,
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

export function historyPage(m: MatchRecord, view: JournalView, page: number) {
  const { audit } = view;
  const total = audit.length;
  const pages = Math.max(1, Math.ceil(total / HISTORY_PAGE_SIZE));
  validateRecord(Number.isSafeInteger(page) && page >= 0 && page < pages);
  const end = total - page * HISTORY_PAGE_SIZE;
  const edit = correctionForms(m, view);
  const entries = audit
    .slice(Math.max(0, end - HISTORY_PAGE_SIZE), end)
    .reverse()
    .map((entry) => ({
      sequence: entry.event.sequence,
      kind: entry.action.type,
      timestamp: entry.event.timestamp,
      superseded: entry.supersededBy !== undefined,
      label: journalEntryLabel(m, entry),
      correction: edit(entry)?.fields,
    }));
  return { page, pages, total, entries };
}

function matchCard(
  lib: Library,
  m: MatchRecord,
  view: JournalView,
  lang: Lang,
  checkoutPage: number,
) {
  const known = gameCatalog.some((g) => g.id === catalogGameId(m.rulesSnapshot));
  const ongoing = m.status === 'in_progress';
  const pendingOwner = ongoing ? pendingFor(lib, m.id)?.owner : undefined;
  const target = Number(m.settingsSnapshot.target ?? m.rulesSnapshot.definition.target);
  const display: ReturnType<typeof controls> = known
    ? controls(m, view, lang, checkoutPage, pendingOwner)
    : { round: '', actions: [], hint: '' };
  const players = sides(m).map(({ id, name }) => {
    const person = m.playersSnapshot.find((p) => p.id === id);
    return {
      ...display.metadata?.[id],
      winner: !!view.projection.winnerIds?.includes(id),
      color: person?.color ?? m.teamsSnapshot.find((t) => t.id === id)?.color,
      photo: person?.avatarImage,
      avatar: person?.avatar,
      grid: display.grid?.[id],
      progress:
        target > 0 ? Math.max(0, Math.min(1, view.projection.totals[id]! / target)) : undefined,
      id,
      name,
      score: String(view.projection.totals[id]),
      active: ongoing && display.active === id,
      detail: [view.projection.winnerIds?.includes(id) ? '🏆' : '', display.details?.[id]]
        .filter(Boolean)
        .join(' '),
    };
  });
  const party = partyView(lib, m, view);
  return {
    ...summary(lib, m, lang),
    ...revisions(m, view, !!pendingOwner),
    party,
    remote: party ? remoteRules(m, { actions: [] }) : remoteRules(m, display),
    dealer: dealer(m, view.state),
    canUndo: undoTarget(m, view) !== undefined,
    history: historyPage(m, view, 0),
    categories: display.categories ?? [],
    checkouts: display.checkouts ?? [],
    checkoutPage: display.checkoutPage ?? 0,
    checkoutTotal: display.checkoutTotal ?? 0,
    dartsThrown: display.dartsThrown ?? [],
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

export function detail(lib: Library, m: MatchRecord, lang: Lang, checkoutPage = 0) {
  const view = journal(lib, m);
  const card = matchCard(lib, m, view, lang, checkoutPage);
  return {
    ...card,
    audience: audienceScore(card, m, view.state, lang),
  };
}

function rankings(
  results: MatchResult[],
  scores?: Map<MatchResult, Readonly<Record<string, number>>>,
) {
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
      return { ...row, opponents, recent, form: { current, best, trend, bestPoints } };
    });
  };
  return { stats: rows('players'), teamStats: rows('teams') };
}
function stats(lib: Library, lang: Lang, completed: MatchRecord[]) {
  const scores = new Map<MatchResult, Readonly<Record<string, number>>>();
  const results = completed.map((m) => {
    const { winnerIds, totals } = projection(lib, m);
    const result = matchResult(m, winnerIds ?? [], totals);
    result.gameName = gameName(result.gameId, lang);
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
    [...buckets].map(([id, group]) => [id, rankings(group, scores)]),
  );
  return { ...rankings(results), results, byGame };
}

function newestFirst(a: MatchRecord, b: MatchRecord) {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? -1 : 1;
  // Switching games pauses one and starts the other in the same transaction.
  return Number(b.status === 'in_progress') - Number(a.status === 'in_progress');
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
    const matches = ordered.map((m) => {
      const row = summaries.get(m);
      if (row?.lang === lang) return row.value;
      const value = summary(lib, m, lang, roster);
      summaries.set(m, { lang, value });
      return value;
    });
    const quick: Record<string, string> = {};
    for (const m of ordered) {
      const game = catalogGameId(m.rulesSnapshot);
      if (
        !quick[game] &&
        (m.status === 'finished' || m.status === 'paused') &&
        rematchRoster(roster, m)
      )
        quick[game] = m.id;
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
