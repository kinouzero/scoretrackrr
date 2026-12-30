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
import { find, newId, save, tables, teamMembers, type Library } from './library';
import { timerClock, timerTimestamp, type TimesUpState } from '#lib/domain/games/times-up';
import { commands, gameOptions, setup } from './games';
import type { Values } from './types';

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

export function undoTarget(m: MatchRecord, { audit }: JournalView) {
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
  unlinkSeries(lib, m.id);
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

export function rosterIndex(lib: Library) {
  const { players, teams } = tables(lib);
  return {
    players: new Map(players.map((p) => [p.id, p])),
    teams: new Map(teams.map((t) => [t.id, t])),
  };
}

// Rematches keep the same people. Names, pictures and each team's internal
// playing order come from the current roster, never a deleted profile.
export function rematchRoster(t: ReturnType<typeof rosterIndex>, m: MatchRecord) {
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

export function unlinkSeries(lib: Library, id: string) {
  const series = lib.data.rematchSeries;
  if (!series) return;
  const remaining = series
    .map((ids) => ids.filter((key) => key !== id))
    .filter((ids) => ids.length >= 2);
  if (remaining.length) lib.data.rematchSeries = remaining;
  else delete lib.data.rematchSeries;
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
  if (!sameOrder) {
    const series = lib.data.rematchSeries ?? [];
    const group = series.find((ids) => ids.includes(m.id));
    lib.data.rematchSeries = group
      ? series.map((ids) => (ids === group ? [...ids, match.id] : ids))
      : [...series, [m.id, match.id]];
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
export function scoreLine(
  roster: ReturnType<typeof sides>,
  totals: Readonly<Record<string, number>>,
) {
  return roster.map((s) => s.name + ' ' + totals[s.id]).join(' · ');
}
export function projection(lib: Library, m: MatchRecord) {
  return lib.restored.get(m) ?? journal(lib, m).projection;
}
