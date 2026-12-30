import { gameSettings } from '#lib/application/game-settings';
import { catalogGameId } from '#lib/domain/games/catalog';
import { dartsMatchOptions } from '#lib/domain/games/darts-match';
import type { MatchRecord } from '#lib/domain/records';
import { gameOptions } from './options';
import {
  BracketConflict,
  competitionProgress,
  eligibleGames,
  formats,
  matchLimit,
  minimumSeeds,
  usesRoundRobin,
  validFirstDay,
  type Competition,
  type CompetitionRoster,
  type CompetitionResult,
} from '#lib/storage/competitions';
import { championshipDays } from '#lib/storage/pairings';
import { validateRecord } from '#lib/storage/errors';
import { find, newId, saveTeam, tables, teamMembers, type Library } from './library';
import { create, places, projection } from './matches';
import type { Values } from './types';

export class CompetitionError extends Error {
  constructor(
    readonly key:
      | 'native.eventLineup'
      | 'native.eventRoster'
      | 'native.lastNightResult'
      | 'native.lastChampionshipResult',
  ) {
    super(key);
  }
}

function currentRoster(lib: Library): CompetitionRoster {
  const { players, teams } = tables(lib);
  return {
    players: new Map(players.map((p) => [p.id, p])),
    teams: new Map(teams.map((team) => [team.id, team])),
    teamMembers,
  };
}

function progress(
  lib: Library,
  event: Competition,
  matches: Map<string, MatchRecord>,
  edit?: CompetitionResult,
) {
  const rounds = event.matchIds.map((id) => {
    if (edit?.match.id === id) return edit;
    const match = matches.get(id)!;
    const score = projection(lib, match);
    return {
      match,
      projection: score,
      ranks:
        event.format === 'night' && score.status === 'finished' ? places(lib, match) : undefined,
    };
  });
  return competitionProgress(event, rounds);
}
function index(lib: Library) {
  return new Map(tables(lib).matches.map((m) => [m.id, m]));
}
export function validateCompetitionEdit(lib: Library, match: MatchRecord, commit = false) {
  const event = lib.data.competitions?.find((e) => e.matchIds.includes(match.id));
  if (!event) return;
  const { finished, pending } = progress(lib, event, index(lib), {
    match,
    projection: projection(lib, match),
  });
  if (!finished && !eligibleGames(event, currentRoster(lib)).length)
    throw new CompetitionError('native.eventRoster');
  if (commit && pending && event.votes) replaceEvent(lib, withoutVotes(event));
}

// A preview uses the proposed lineups without touching the actual teams or ballots.
export function rosterConflict(lib: Library, preview?: ReadonlyMap<string, readonly string[]>) {
  if (!lib.data.competitions?.length) return;
  const roster = currentRoster(lib);
  if (preview) roster.teamMembers = (team) => preview.get(team.id) ?? teamMembers(team);
  let matches: Map<string, MatchRecord> | undefined;
  for (const event of lib.data.competitions) {
    if (event.closed) continue;
    if (preview && (!event.teams || !event.members.some((team) => preview.has(team.id)))) continue;
    const games: readonly string[] = eligibleGames(event, roster);
    if (!games.length && !progress(lib, event, (matches ??= index(lib))).finished) return event;
    if (!preview && event.votes?.some((game) => !games.includes(game)))
      replaceEvent(lib, withoutVotes(event));
  }
}

// Validate the tentative team/player tables, including implicit edits during player deletion.
export function validateRosterChange(lib: Library) {
  if (rosterConflict(lib)) throw new CompetitionError('native.eventRoster');
}

// Keep only editable options, never participant IDs, a private deck or a past cork winner.
function replaySettings(gameId: string, match: MatchRecord) {
  const rules = match.rulesSnapshot.definition;
  const settings = match.settingsSnapshot;
  const values: Values = {};
  for (const { id } of gameOptions(gameId, 'en').options) {
    if (id === 'cork') continue;
    const value = settings[id] ?? rules[id];
    if (value !== undefined) values[id] = String(value);
  }
  for (const { key, enabled } of gameSettings(match.rulesSnapshot)) values[key] = String(enabled);
  if (gameId === 'skull-king') values.rascal = String(rules.scoring === 'rascal');
  if (gameId === 'yams') values.fixedFourKind = String(rules.fourKind === 'fixed40');
  if (gameId === 'darts') values.entry = settings.dartsEntry === 'visit' ? 'visit' : 'dart';
  if (settings.dartsMatch) {
    const series = dartsMatchOptions(settings.dartsMatch);
    values.legs = (series.legsFormat ?? '') + series.legsToWin;
    values.sets = (series.setsFormat ?? '') + (series.setsToWin ?? 1);
    values.startingRule = series.startingRule;
  }
  return values;
}

function replayGames(lib: Library, source: Competition) {
  if (!source.matchIds.length) return source.presets ?? [];
  const matches = index(lib);
  const latest = new Map<string, MatchRecord>();
  for (const id of source.matchIds) {
    const match = matches.get(id)!;
    latest.set(catalogGameId(match.rulesSnapshot), match);
  }
  // A partial replay updates the games played without discarding the rest of the night.
  const presets = new Map(source.presets?.map(({ gameId, values }) => [gameId, values]));
  for (const [gameId, match] of latest) presets.set(gameId, replaySettings(gameId, match));
  return Array.from(presets, ([gameId, values]) => ({ gameId, values }));
}

export function newCompetition(
  lib: Library,
  name: string,
  format: string,
  teams: boolean,
  members: string[],
  gameId: string,
  firstDay?: number,
  repeatId?: string,
) {
  const events = lib.data.competitions ?? [];
  validateRecord(
    events.length < 256 &&
      typeof name === 'string' &&
      !!name.trim() &&
      name.trim().length <= 60 &&
      formats.some((f) => f === format) &&
      (format !== 'championship' || validFirstDay(firstDay)) &&
      Array.isArray(members) &&
      members.length >= minimumSeeds(format) &&
      (format !== 'melee' || !teams) &&
      members.length <= 16 &&
      new Set(members).size === members.length,
  );
  const records = tables(lib);
  const roster = members.map((id) => {
    if (teams) {
      const team = find(records.teams, id);
      return { id, name: team.name };
    }
    const player = find(records.players, id);
    return { id, name: player.displayName };
  });
  const event: Competition = {
    id: newId(),
    name: name.trim(),
    format: format as Competition['format'],
    teams,
    members: roster,
    ...(format === 'championship' && { firstDay }),
    ...(usesRoundRobin(format) && { balancedOpeners: true }),
    gameId: format === 'night' ? '' : gameId,
    matchIds: [],
    closed: false,
  };
  if (repeatId !== undefined) {
    const presets = replayGames(lib, find(events, repeatId)).filter(
      (preset) => !event.gameId || preset.gameId === event.gameId,
    );
    if (presets.length) event.presets = presets;
  }
  if ((format !== 'night' && !gameId) || !eligibleGames(event, currentRoster(lib)).length)
    throw new CompetitionError('native.eventLineup');
  lib.data.competitions = [event, ...events];
  return event.id;
}
function replaceEvent(lib: Library, event: Competition) {
  lib.data.competitions = lib.data.competitions!.map((row) => (row.id === event.id ? event : row));
}
function withoutVotes(event: Competition): Competition {
  const updated = { ...event };
  delete updated.votes;
  return updated;
}

// Only the last fixture can be pending in a validated competition. Roster and
// ballot changes do not need to replay the standings to check that condition.
function requireIdleEvent(lib: Library, event: Competition) {
  const last = event.matchIds.at(-1);
  validateRecord(last === undefined || find(tables(lib).matches, last).status === 'finished');
}

function nightLineup(event: Competition) {
  return event.active ?? event.members.map((p) => p.id);
}

export function voteNight(
  lib: Library,
  id: string,
  gameId: string,
  voter: string | undefined,
  count: number | undefined,
  expected: number | undefined,
) {
  const event = find(lib.data.competitions ?? [], id);
  const votes = event.votes ?? [];
  validateRecord(
    event.format === 'night' &&
      !event.closed &&
      expected === event.matchIds.length &&
      count === votes.length,
  );
  if (gameId === '') {
    validateRecord(votes.length > 0);
    replaceEvent(lib, withoutVotes(event));
    return;
  }
  requireIdleEvent(lib, event);
  validateRecord(
    !!voter &&
      nightLineup(event)[count] === voter &&
      eligibleGames(event, currentRoster(lib)).some((game) => game === gameId),
  );
  // Only keep the tally. The ordered list of voters never accompanies individual ballots.
  replaceEvent(lib, { ...event, votes: [...votes, gameId].sort() });
}

function ballot(event: Competition, ids: string[]) {
  const votes = event.votes;
  if (!votes) return;
  const totals = new Map<string, number>();
  const complete = votes.length === ids.length;
  if (complete) for (const id of votes) totals.set(id, (totals.get(id) ?? 0) + 1);
  return {
    count: votes.length,
    results: [...totals].map(([id, count]) => ({ id, count })).sort((a, b) => b.count - a.count),
  };
}
export function changeNight(
  lib: Library,
  id: string,
  members: string[],
  expected: number | undefined,
) {
  const event = find(lib.data.competitions ?? [], id);
  validateRecord(
    event.format === 'night' &&
      !event.closed &&
      event.matchIds.length === expected &&
      Array.isArray(members) &&
      members.length >= 2 &&
      members.length <= 16 &&
      new Set(members).size === members.length,
  );
  requireIdleEvent(lib, event);
  const active = nightLineup(event);
  if (active.length === members.length && active.every((id, i) => id === members[i])) return false;
  const current = currentRoster(lib);
  const names = new Map(event.members.map((p) => [p.id, p]));
  for (const key of members) {
    const name = event.teams ? current.teams.get(key)?.name : current.players.get(key)?.displayName;
    validateRecord(!!name);
    if (!names.has(key)) names.set(key, { id: key, name });
  }
  const updated = { ...withoutVotes(event), active: members, members: [...names.values()] };
  if (names.size > 256 || !eligibleGames(updated, current).length)
    throw new CompetitionError('native.eventLineup');
  replaceEvent(lib, updated);
  return true;
}
export function playFixture(
  lib: Library,
  id: string,
  gameId: string,
  values: Values,
  expected: number | undefined,
) {
  const event = find(lib.data.competitions ?? [], id);
  const { next } = progress(lib, event, index(lib));
  validateRecord(
    !!next &&
      expected === event.matchIds.length &&
      expected < matchLimit(event) &&
      eligibleGames(event, currentRoster(lib)).some((id) => id === gameId),
  );
  if (event.votes) {
    const results = ballot(event, next.ids)!.results;
    validateRecord(
      !!results.length &&
        results.some((item) => item.id === gameId && item.count === results[0]!.count),
    );
  }
  const ids =
    next.pairs?.map((members) => {
      const existing = tables(lib).teams.find((t) => {
        if (t.deletedAt || t.archivedAt) return false;
        const lineup = teamMembers(t);
        return lineup.length === members.length && lineup.every((id, i) => members[i] === id);
      });
      if (existing) return existing.id;
      const name = members.map((id) => find(tables(lib).players, id).displayName).join(' & ');
      return saveTeam(
        lib,
        { members, name: Array.from(name).slice(0, 60).join('') },
        lib.data.exportedAt,
      ).savedId;
    }) ?? next.ids;
  const match = create(lib, gameId, event.teams || !!next.pairs, ids, values);
  replaceEvent(lib, { ...withoutVotes(event), matchIds: [...event.matchIds, match.id] });
  return match;
}
export function finishNight(lib: Library, id: string, format: 'night' | 'championship' = 'night') {
  const event = find(lib.data.competitions ?? [], id);
  validateRecord(event.format === format && !event.closed && !!event.matchIds.length);
  requireIdleEvent(lib, event);
  replaceEvent(lib, { ...withoutVotes(event), closed: true });
}
export function removeCompetition(lib: Library, id: string) {
  const events = lib.data.competitions ?? [];
  find(events, id);
  lib.data.competitions = events.filter((event) => event.id !== id);
  if (!lib.data.competitions.length) delete lib.data.competitions;
}
export function detachMatch(lib: Library, id: string) {
  const event = lib.data.competitions?.find((e) => e.matchIds.includes(id));
  if (!event) return;
  // Two-person championships repeat the same pair on every date. A lineup
  // check alone would silently move every later result to an earlier date.
  if (event.format === 'championship' && event.matchIds.at(-1) !== id) throw new BracketConflict();
  const updated = { ...event, matchIds: event.matchIds.filter((m) => m !== id) };
  if (updated.closed && !updated.matchIds.length)
    throw new CompetitionError(
      event.format === 'championship' ? 'native.lastChampionshipResult' : 'native.lastNightResult',
    );
  const { finished } = progress(lib, updated, index(lib));
  if (!finished && !eligibleGames(updated, currentRoster(lib)).length)
    throw new CompetitionError('native.eventRoster');
  replaceEvent(lib, updated);
}
function championshipSchedule(
  event: Competition,
  roster: ReadonlyMap<string, string>,
  summaries: ReadonlyMap<string, { summary: string }>,
  pending: boolean,
) {
  // Send only the active cycle. The complete results remain accessible in the event history.
  const ids = [...roster.keys()];
  const perCycle = (ids.length * (ids.length - 1)) / 2;
  const active = event.matchIds.length - Number(pending);
  const cycle = Math.floor(active / perCycle);
  let position = cycle * perCycle;
  return [...championshipDays(ids, cycle, 1, event.balancedOpeners)].map(
    ({ round, bye, pairs }) => ({
      round,
      day: event.firstDay! + 7 * (round - 1),
      bye: bye && roster.get(bye),
      fixtures: pairs.map((pair) => {
        const current = position++;
        const id = event.matchIds[current];
        return {
          names: pair.map((side) => roster.get(side)),
          active: current === active,
          summary: id && summaries.get(id)?.summary,
        };
      }),
    }),
  );
}

export function competitionViews(
  lib: Library,
  rows: readonly { id: string; name: string; summary: string }[],
) {
  if (!lib.data.competitions?.length) return [];
  const matches = index(lib);
  const summaries = new Map(rows.map((row) => [row.id, row]));
  const current = currentRoster(lib);
  return lib.data.competitions.map((event) => {
    const { table, played, next, pending, finished, champion } = progress(lib, event, matches);
    const roster = new Map(event.members.map((m) => [m.id, m.name]));
    return {
      id: event.id,
      name: event.name,
      teams: event.teams || event.format === 'melee',
      format: event.format,
      gameId: event.gameId,
      members: event.active ?? [...roster.keys()],
      table,
      champion,
      finished,
      pending,
      schedule:
        !finished && event.format === 'championship'
          ? championshipSchedule(event, roster, summaries, !!pending)
          : undefined,
      next: next && {
        stage: next.stage,
        ids: next.ids,
        round: next.round,
        bye: next.bye && roster.get(next.bye),
        pairs: next.pairs,
        vote: ballot(event, next.ids),
        presets: event.presets,
        names:
          next.pairs?.map((pair) => pair.map((id) => roster.get(id)).join(' & ')) ??
          next.ids.map((id) => roster.get(id)),
        games: eligibleGames(event, current),
      },
      played: played.map(({ id, stage, round }) => {
        const row = summaries.get(id)!;
        return { id, stage, round, name: row.name, summary: row.summary };
      }),
    };
  });
}
