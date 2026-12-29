import type { MatchRecord, ScoreEventRecord } from '#lib/domain/records';
import { createGame, matchEngineConfig } from '#lib/domain/games/engine';
import {
  competitionProgress,
  eligibleGames,
  formats,
  minimumSeeds,
  type Competition,
  type CompetitionRoster,
  type CompetitionResult,
} from '#lib/storage/competitions';
import { validateRecord } from '#lib/storage/errors';
import { find, newId, saveTeam, tables, teamMembers, type Library } from './library';
import { create, journal, projection } from './matches';
import type { Values } from './types';

export class CompetitionError extends Error {
  constructor(
    readonly key: 'native.eventLineup' | 'native.eventRoster' | 'native.lastNightResult',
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
export function validateCompetitionEdit(lib: Library, match: MatchRecord) {
  const event = lib.data.competitions?.find((e) => e.matchIds.includes(match.id));
  if (!event) return;
  const { finished } = progress(lib, event, index(lib), {
    match,
    projection: projection(lib, match),
  });
  if (!finished && !eligibleGames(event, currentRoster(lib)).length)
    throw new CompetitionError('native.eventRoster');
}

// Validate the tentative team/player tables before committing any changes, including
// the implicit team edits that happen when several players are removed together.
export function validateRosterChange(lib: Library) {
  if (!lib.data.competitions?.length) return;
  const roster = currentRoster(lib);
  const matches = index(lib);
  for (const event of lib.data.competitions) {
    if (
      !event.closed &&
      !eligibleGames(event, roster).length &&
      !progress(lib, event, matches).finished
    )
      throw new CompetitionError('native.eventRoster');
  }
}
export function newCompetition(
  lib: Library,
  name: string,
  format: string,
  teams: boolean,
  members: string[],
  gameId: string,
) {
  const events = lib.data.competitions ?? [];
  validateRecord(
    events.length < 256 &&
      typeof name === 'string' &&
      !!name.trim() &&
      name.trim().length <= 60 &&
      formats.some((f) => f === format) &&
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
    gameId: format === 'night' ? '' : gameId,
    matchIds: [],
    closed: false,
  };
  if ((format !== 'night' && !gameId) || !eligibleGames(event, currentRoster(lib)).length)
    throw new CompetitionError('native.eventLineup');
  lib.data.competitions = [event, ...events];
  return event.id;
}
function replaceEvent(lib: Library, event: Competition) {
  lib.data.competitions = lib.data.competitions!.map((row) => (row.id === event.id ? event : row));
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
  validateRecord(!progress(lib, event, index(lib)).pending);
  const current = currentRoster(lib);
  const names = new Map(event.members.map((p) => [p.id, p]));
  for (const key of members) {
    const name = event.teams ? current.teams.get(key)?.name : current.players.get(key)?.displayName;
    validateRecord(!!name);
    if (!names.has(key)) names.set(key, { id: key, name });
  }
  const updated = { ...event, active: members, members: [...names.values()] };
  if (names.size > 256 || !eligibleGames(updated, current).length)
    throw new CompetitionError('native.eventLineup');
  replaceEvent(lib, updated);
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
      expected < 512 &&
      eligibleGames(event, currentRoster(lib)).some((id) => id === gameId),
  );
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
  replaceEvent(lib, { ...event, matchIds: [...event.matchIds, match.id] });
  return match;
}
export function finishNight(lib: Library, id: string) {
  const event = find(lib.data.competitions ?? [], id);
  const { pending } = progress(lib, event, index(lib));
  validateRecord(!pending && event.format === 'night' && !event.closed && !!event.matchIds.length);
  replaceEvent(lib, { ...event, closed: true });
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
  const updated = { ...event, matchIds: event.matchIds.filter((m) => m !== id) };
  if (updated.closed && !updated.matchIds.length)
    throw new CompetitionError('native.lastNightResult');
  const { finished } = progress(lib, updated, index(lib));
  if (!finished && !eligibleGames(updated, currentRoster(lib)).length)
    throw new CompetitionError('native.eventRoster');
  replaceEvent(lib, updated);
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
      table,
      champion,
      finished,
      pending,
      next: next && {
        stage: next.stage,
        ids: next.ids,
        round: next.round,
        bye: next.bye && roster.get(next.bye),
        pairs: next.pairs,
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
