import type {
  MatchProjectionRecord,
  MatchRecord,
  PlayerRecord,
  TeamRecord,
} from '#lib/domain/records';
import { gameCatalog, catalogGameId } from '#lib/domain/games/catalog';
import { gameLineup } from '#lib/domain/games/lineup';
import { matchEngineConfig } from '#lib/domain/games/engine';
import { validateRecord } from './errors';
import type { Backup } from './backup';
import { championshipDays, meleeRounds, partnerRounds, swissRound } from './pairings';

export const formats = [
  'night',
  'league',
  'championship',
  'groups',
  'knockout',
  'melee',
  'swiss',
] as const;
export type Competition = {
  id: string;
  name: string;
  format: (typeof formats)[number];
  teams: boolean;
  members: { id: string; name: string }[];
  active?: string[];
  votes?: string[];
  // An independent copy so removing the original night cannot change this one.
  presets?: { gameId: string; values: Record<string, string> }[];
  firstDay?: number;
  // Absent in older saves, whose original opening order must survive replay.
  balancedOpeners?: true;
  gameId: string;
  matchIds: string[];
  closed: boolean;
};
type Standing = Competition['members'][number] & {
  points: number;
  played: number;
  wins: number;
  group: string;
  rank: number;
};
type Stage =
  'swiss' | 'melee' | 'night' | 'league' | 'championship' | 'A' | 'B' | 'round' | 'semi' | 'final';
type RoundInfo = { round?: number; bye?: string; pairs?: string[][] };
type Fixture = { stage: Stage; ids: string[] } & RoundInfo;
export function minimumSeeds(format: string) {
  return ['groups', 'swiss', 'melee'].includes(format) ? 4 : 2;
}
export function usesRoundRobin(format: string) {
  return ['league', 'championship', 'groups', 'melee'].includes(format);
}
export function validFirstDay(day: number | undefined) {
  // Calendar days since 1970-01-01. Dates never move when the device changes time zones.
  return (
    day !== undefined &&
    Number.isSafeInteger(day) &&
    day >= 0 &&
    day < Date.UTC(2200, 0, 1) / 86_400_000
  );
}
export function matchLimit(event: Competition) {
  return event.format === 'championship' ? 50_000 : 512;
}
export type CompetitionResult = {
  match: MatchRecord;
  projection: MatchProjectionRecord;
  ranks?: ReadonlyMap<string, number>;
};
export class BracketConflict extends Error {}
function requireFixture(condition: boolean) {
  if (!condition) throw new BracketConflict();
}
function compare(a: Standing, b: Standing) {
  return b.points - a.points || b.wins - a.wins;
}
function ordered(rows: Standing[], reached?: Map<string, number>) {
  const order = (a: Standing, b: Standing) =>
    (reached?.get(b.id) ?? 0) - (reached?.get(a.id) ?? 0) || compare(a, b);
  const sorted = rows.slice().sort(order);
  let rank = 1;
  return sorted.map((row, index) => {
    if (index && order(sorted[index - 1]!, row)) rank = index + 1;
    return { ...row, rank };
  });
}

// Fixtures are derived from finished matches. A tie in an elimination round repeats the match.
export function competitionProgress(event: Competition, results: CompetitionResult[]) {
  const ids = event.members.map((p) => p.id);
  const standings = new Map(
    event.members.map((p, i) => [
      p.id,
      {
        ...p,
        points: 0,
        played: 0,
        wins: 0,
        rank: 0,
        group: event.format === 'groups' ? (i % 2 === 0 ? 'A' : 'B') : '',
      },
    ]),
  );
  const played: { id: string; stage: Stage; round?: number }[] = [];
  // Advancement takes precedence over points when byes or uneven pools are in play.
  const reached = new Map<string, number>();
  let cursor = 0;
  let next: Fixture | undefined;
  let pending: string | undefined;
  let champion: string | undefined;
  const take = (pair: string[], stage: Stage, info: RoundInfo = {}) => {
    const result = results[cursor++];
    if (!result) {
      next = { stage, ids: pair, ...info };
      return;
    }
    const { match, projection } = result;
    const roster = matchEngineConfig(match) as { ownerIds: string[] };
    const sides = info.pairs ? match.teamsSnapshot.map((t) => t.id) : pair;
    if (info.pairs) {
      requireFixture(
        info.pairs.length === sides.length &&
          info.pairs.every((members, i) => {
            const ids = match.teamsSnapshot[i]!.playerIds;
            return ids.length === 2 && members.every((id, j) => id === ids[j]);
          }),
      );
    }
    requireFixture(
      match.mode === (event.teams || info.pairs ? 'teams' : 'individual') &&
        (!event.gameId || catalogGameId(match.rulesSnapshot) === event.gameId) &&
        sides.length === roster.ownerIds.length &&
        sides.every((id) => roster.ownerIds.includes(id)),
    );
    played.push({ id: match.id, stage, round: info.round });
    if (projection.status !== 'finished') {
      requireFixture(['paused', 'in_progress', 'draft'].includes(projection.status));
      pending = match.id;
      return;
    }
    const winners = projection.winnerIds ?? [];
    for (const [i, side] of sides.entries()) {
      const win = winners.length === 1 && winners[0] === side;
      for (const id of info.pairs?.[i] ?? [side]) {
        const row = standings.get(id)!;
        row.played++;
        if (win) row.wins++;
        if (stage === 'night') {
          const rank = result.ranks?.get(id);
          if (rank !== undefined) row.points += Math.max(0, pair.length - rank);
        } else if (['league', 'championship', 'A', 'B', 'swiss', 'melee'].includes(stage)) {
          row.points += win ? 3 : winners.includes(side) || !winners.length ? 1 : 0;
        } else if (win) row.points += 3;
      }
    }
    return winners.length === 1 ? winners[0] : '';
  };
  const roundRobin = (sides: string[], stage: Stage) => {
    for (const { pairs } of partnerRounds(sides, event.balancedOpeners)) {
      for (const pair of pairs) if (take(pair, stage) === undefined) return false;
    }
    return true;
  };
  const bracket = (start: string[]) => {
    let remaining = start;
    let round = 1;
    // Put byes in the first round only. Keep the original seed order deterministic.
    while (remaining.length > 1) {
      for (const id of remaining) reached.set(id, round);
      let byes = 1;
      while (byes < remaining.length) byes *= 2;
      byes -= remaining.length;
      const advanced = remaining.slice(0, byes);
      const stage =
        remaining.length === 2 ? 'final' : remaining.length <= 4 && byes === 0 ? 'semi' : 'round';
      for (let j = byes; j < remaining.length; j += 2) {
        const pair = remaining.slice(j, j + 2);
        let winner = take(pair, stage);
        while (winner === '') winner = take(pair, stage);
        if (!winner) return;
        advanced.push(winner);
      }
      remaining = advanced;
      round++;
    }
    champion = remaining[0];
    if (champion) reached.set(champion, round);
  };
  if (event.format === 'melee') {
    for (const info of meleeRounds(ids, event.balancedOpeners)) {
      if (
        take(
          info.pairs.map((pair) => pair[0]!),
          'melee',
          info,
        ) === undefined
      )
        break;
    }
  } else if (event.format === 'swiss') {
    const opponents = new Map(ids.map((id) => [id, new Set<string>()]));
    const rests = new Set<string>();
    const rounds = Math.max(3, Math.ceil(Math.log2(ids.length)));
    roundsLoop: for (let round = 1; round <= rounds; round++) {
      const { pairs, bye } = swissRound(ordered([...standings.values()]), opponents, rests);
      if (bye) standings.get(bye)!.points += 3;
      for (const pair of pairs) {
        if (take(pair, 'swiss', { round, bye }) === undefined) break roundsLoop;
      }
    }
  } else if (event.format === 'night') {
    while (cursor < results.length) {
      const { match, projection } = results[cursor]!;
      // Past nights retain their own lineups. Only the next match uses the new order.
      const actual = (matchEngineConfig(match) as { ownerIds: string[] }).ownerIds;
      const pair =
        event.active && projection.status === 'finished' ? actual : (event.active ?? ids);
      requireFixture(
        pair.length >= 2 && pair.length <= 16 && pair.every((id) => standings.has(id)),
      );
      if (take(pair, 'night') === undefined) break;
    }
    if (!pending && !event.closed) next = { stage: 'night', ids: event.active ?? ids };
  } else if (event.format === 'championship') {
    // Repeat the same schedule with home and away reversed on each pass.
    requireFixture(ids.length >= 2);
    const cycles = Math.floor((2 * results.length) / (ids.length * (ids.length - 1))) + 1;
    for (const { pairs, round, bye } of championshipDays(ids, 0, cycles, event.balancedOpeners)) {
      for (const pair of pairs) {
        if (event.closed && cursor >= results.length) break;
        if (take(pair, 'championship', { round, bye }) === undefined) break;
      }
      if (next || pending || (event.closed && cursor === results.length)) break;
    }
  } else if (event.format === 'league') roundRobin(ids, 'league');
  else if (event.format === 'knockout') bracket(ids);
  else {
    const a = ids.filter((_, i) => i % 2 === 0),
      b = ids.filter((_, i) => i % 2 === 1);
    if (roundRobin(a, 'A') && roundRobin(b, 'B')) {
      const qualify = (group: string[]) =>
        ordered(group.map((id) => standings.get(id)!))
          .slice(0, 2)
          .map((p) => p.id);
      const [a1, a2] = qualify(a),
        [b1, b2] = qualify(b);
      bracket([a1!, b2!, b1!, a2!]);
    }
  }
  requireFixture(
    played.length === results.length &&
      (!event.closed || (['night', 'championship'].includes(event.format) && !pending)),
  );
  const table = ordered(
    [...standings.values()].filter(
      (row) => !event.active || row.played || event.active.includes(row.id),
    ),
    reached,
  );
  const finished = !next && !pending;
  if (finished && !champion && table[1]?.rank !== 1) champion = table[0]?.id;
  return { next, pending, champion, table, played, finished };
}

export type CompetitionRoster = {
  players: ReadonlyMap<string, PlayerRecord>;
  teams: ReadonlyMap<string, TeamRecord>;
  teamMembers: (team: TeamRecord) => readonly string[];
};

// Game nights and rotating pairs put all active sides in one match. Head-to-head
// events must accommodate any combination, including the two largest teams.
export function eligibleGames(event: Competition, roster: CompetitionRoster) {
  const people = new Set<string>();
  const sizes: number[] = [];
  const selected = event.active ?? event.members.map((p) => p.id);
  for (const id of selected) {
    let members: readonly string[] = [id];
    if (event.teams) {
      const team = roster.teams.get(id);
      if (!team || team.deletedAt || team.archivedAt) return [];
      members = roster.teamMembers(team);
      if (!members.length) return [];
      sizes.push(members.length);
    }
    for (const person of members) {
      const player = roster.players.get(person);
      if (!player || player.deletedAt || player.archivedAt || people.has(person)) return [];
      people.add(person);
    }
  }
  const melee = event.format === 'melee';
  const count =
    event.format === 'night' ? selected.length : melee ? Math.floor(selected.length / 2) : 2;
  if (melee) sizes.push(...Array<number>(count).fill(2));
  const players = sizes
    .sort((a, b) => b - a)
    .slice(0, count)
    .reduce((sum, n) => sum + n, 0);
  if (players > 256) return [];
  return gameCatalog
    .filter(({ id }) => {
      if (event.gameId && id !== event.gameId) return false;
      const spec = gameLineup(id);
      if (count < spec.min || count > spec.max) return false;
      if (!event.teams && !melee) return spec.teams !== 'only';
      if (id === 'belote') return sizes.every((n) => n === 2);
      if (id === 'times-up') return sizes.every((n) => n >= 2) && players <= 12;
      return spec.teams !== 'none';
    })
    .map((game) => game.id);
}

const key = (id: unknown): id is string =>
  typeof id === 'string' && id.length <= 128 && !!id.trim();
function validPresets(presets: NonNullable<Competition['presets']>) {
  const games = new Set<string>(gameCatalog.map(({ id }) => id));
  return (
    Array.isArray(presets) &&
    presets.length <= games.size &&
    presets.every(
      (preset) =>
        !!preset &&
        Object.keys(preset).length === 2 &&
        games.delete(preset.gameId) &&
        !!preset.values &&
        typeof preset.values === 'object' &&
        !Array.isArray(preset.values) &&
        Object.keys(preset.values).length <= 16 &&
        Object.entries(preset.values).every(
          ([name, value]) =>
            /^[a-z][a-zA-Z0-9]{0,31}$/.test(name) &&
            name !== 'partyDeck' &&
            name !== 'cork' &&
            typeof value === 'string' &&
            value.length <= 32,
        ),
    )
  );
}

export function validateCompetitions(
  data: Backup,
  projections: MatchProjectionRecord[],
  roster: CompetitionRoster,
) {
  if (!Object.hasOwn(data, 'competitions')) return;
  const events = data.competitions;
  validateRecord(data.schemaVersion === 7 && Array.isArray(events) && events.length <= 256);
  const seen = new Set<string>(),
    linked = new Set<string>();
  const matches = new Map((data.tables.matches as unknown as MatchRecord[]).map((m) => [m.id, m]));
  const byId = new Map(projections.map((p) => [p.matchId, p]));
  for (const event of events) {
    validateRecord(
      !!event &&
        Object.keys(event).length ===
          8 +
            ['active', 'votes', 'firstDay', 'balancedOpeners', 'presets'].filter((key) =>
              Object.hasOwn(event, key),
            ).length &&
        key(event.id) &&
        !seen.has(event.id) &&
        key(event.name) &&
        event.name.length <= 60 &&
        formats.includes(event.format) &&
        (event.presets === undefined || validPresets(event.presets)) &&
        (event.balancedOpeners === undefined ||
          (event.balancedOpeners === true && usesRoundRobin(event.format))) &&
        (event.format === 'championship'
          ? validFirstDay(event.firstDay)
          : event.firstDay === undefined) &&
        typeof event.teams === 'boolean' &&
        typeof event.closed === 'boolean' &&
        (event.format === 'night'
          ? event.gameId === ''
          : gameCatalog.some((g) => g.id === event.gameId)) &&
        Array.isArray(event.members) &&
        event.members.length >= minimumSeeds(event.format) &&
        (event.format !== 'melee' || !event.teams) &&
        event.members.length <= (event.active ? 256 : 16) &&
        event.members.every(
          (p) =>
            !!p &&
            Object.keys(p).length === 2 &&
            key(p.id) &&
            key(p.name) &&
            (event.teams ? roster.teams : roster.players).has(p.id),
        ) &&
        new Set(event.members.map((p) => p.id)).size === event.members.length &&
        (event.active === undefined ||
          (event.format === 'night' &&
            Array.isArray(event.active) &&
            event.active.length >= 2 &&
            event.active.length <= 16 &&
            new Set(event.active).size === event.active.length &&
            event.active.every((id) => event.members.some((p) => p.id === id)))) &&
        Array.isArray(event.matchIds) &&
        event.matchIds.length <= matchLimit(event) &&
        (!event.closed || event.matchIds.length > 0),
    );
    seen.add(event.id);
    const results = event.matchIds.map((id) => {
      validateRecord(!linked.has(id) && matches.has(id) && byId.has(id));
      linked.add(id);
      return { match: matches.get(id)!, projection: byId.get(id)! };
    });
    // Completed fixtures rely on snapshots, including when a profile has since been deleted.
    const { finished, next } = competitionProgress(event, results);
    if (event.votes !== undefined) {
      const games: readonly string[] = eligibleGames(event, roster);
      validateRecord(
        event.format === 'night' &&
          !!next &&
          Array.isArray(event.votes) &&
          event.votes.length > 0 &&
          event.votes.length <= next.ids.length &&
          event.votes.every((id) => games.includes(id)),
      );
    }
    validateRecord(finished || eligibleGames(event, roster).length > 0);
  }
}
