import { previewMerge } from './merge';
import { personal } from './personal';
import type { CricketState } from '#lib/domain/games/cricket';
import type { DartsMatchState } from '#lib/domain/games/darts-match';
import { catalogGameId, gameCatalog } from '#lib/domain/games/catalog';
import { createGame, matchEngineConfig } from '#lib/domain/games/engine';
import { matchResult } from '#lib/domain/dashboard';
import { scoreSlots } from '#lib/domain/score-slots';
import { validateRecord } from '#lib/storage/errors';
import { find, tables, teamMembers, type Library } from './library';
import { journal, places, projection, sides } from './matches';
import { scorecard } from './board';
import { activeSeconds, eventIndex, observed, suggestions } from './playing-time';
import { competitionProgress } from '#lib/storage/competitions';

type Request = {
  action: string;
  matchId?: string;
  owner?: string;
  id?: string;
  gameId?: string;
  teams?: boolean;
  members?: string[];
  minutes?: number;
  count?: number;
  from?: number;
  to?: number;
};
type PeriodRow = {
  id: string;
  name: string;
  rating: number;
  recentChanges: number[];
  played: number;
  wins: number;
  seconds: number;
  run: number;
  badges: Set<string>;
};
const finished = (lib: Library) =>
  tables(lib)
    .matches.filter((m) => m.status === 'finished')
    .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
function season(lib: Library, req: Request) {
  const { gameId, from = 0, to = 8640000000000000, teams = false } = req;
  validateRecord(
    Number.isSafeInteger(from) &&
      Number.isSafeInteger(to) &&
      from < to &&
      gameCatalog.some((g) => g.id === gameId),
  );
  const results = new Map<string, PeriodRow>();
  const events = eventIndex(lib);
  let seconds = 0,
    count = 0;
  for (const m of finished(lib)) {
    const stamp = Date.parse(m.createdAt);
    if (
      stamp < from ||
      stamp >= to ||
      m.mode !== (teams ? 'teams' : 'individual') ||
      catalogGameId(m.rulesSnapshot) !== gameId
    )
      continue;
    const duration = activeSeconds(lib, m, events.get(m.id));
    count++;
    seconds += duration;
    const order = places(lib, m, events.get(m.id));
    const winners = projection(lib, m).winnerIds ?? [];
    const entries = sides(m).map((side) => {
      let row = results.get(side.id);
      if (!row) {
        row = {
          ...side,
          rating: 1500,
          recentChanges: [],
          played: 0,
          wins: 0,
          run: 0,
          seconds: 0,
          badges: new Set(),
        };
        results.set(side.id, row);
      }
      row.name = side.name;
      const win = winners.length === 1 && winners.includes(side.id);
      row.played++;
      row.seconds += duration;
      row.run = win ? row.run + 1 : 0;
      if (win) row.wins++;
      if (row.wins) row.badges.add('first');
      if (row.run >= 10) row.badges.add('streak');
      if (row.played >= 25) row.badges.add('veteran');
      const rank = order.get(side.id);
      validateRecord(rank !== undefined);
      return { row, start: row.rating, rank };
    });
    if (gameId === 'darts')
      for (const s of scorecard(m, journal(lib, m)).stats) {
        if (s.best === 180) results.get(s.id)?.badges.add('maximum');
      }
    if (gameId === 'yams') {
      const state = journal(lib, m).state as { grid?: Record<string, (number | null)[]> };
      for (const { row } of entries) {
        const grid = state.grid?.[row.id];
        if (grid?.[11] === 50) row.badges.add('yams');
        if (grid?.length === 13 && grid.every((p) => p !== null && p > 0))
          row.badges.add('complete');
      }
    }
    // Each match carries the same weight. Compute every change against pre-match ratings.
    for (const a of entries) {
      for (const b of entries) {
        if (a === b) continue;
        const actual = a.rank === b.rank ? 0.5 : a.rank < b.rank ? 1 : 0;
        const expected = 1 / (1 + 10 ** ((b.start - a.start) / 400));
        a.row.rating += (32 * (actual - expected)) / (entries.length - 1);
      }
      // Keep fractional ratings for predictions, but show the difference between displayed scores.
      const changes = a.row.recentChanges;
      changes.push(Math.round(a.row.rating) - Math.round(a.start));
      if (changes.length > 5) changes.shift();
    }
  }
  const rows = [...results.values()]
    .map(({ badges, rating, ...row }) => ({
      ...row,
      rank: 0,
      rating: Math.round(rating),
      badges: [...badges],
    }))
    .sort((a, b) => b.rating - a.rating || b.wins - a.wins || a.name.localeCompare(b.name));
  let rank = 0;
  for (const [index, row] of rows.entries()) {
    if (row.rating !== rows[index - 1]?.rating) rank = index + 1;
    row.rank = rank;
  }
  return { rows, seconds, count, average: count ? Math.round(seconds / count) : 0 };
}
function participants(lib: Library, members: string[], teams: boolean) {
  validateRecord(
    Array.isArray(members) &&
      members.length > 0 &&
      members.length <= 64 &&
      new Set(members).size === members.length,
  );
  const { players, teams: groups } = tables(lib);
  const people = teams
    ? members.flatMap((id) => {
        const team = find(groups, id);
        validateRecord(!team.archivedAt && !team.deletedAt);
        return teamMembers(team);
      })
    : members;
  validateRecord(people.length <= 256 && new Set(people).size === people.length);
  for (const id of people) {
    const player = find(players, id);
    validateRecord(!player.archivedAt && !player.deletedAt);
  }
}
function balance(lib: Library, members: string[], count: number) {
  validateRecord(
    Number.isSafeInteger(count) && count >= 2 && count <= Math.min(members.length / 2, 16),
  );
  const history = new Map(
    members.map((id) => [id, { wins: 1, played: 2, pairs: new Map<string, number>() }]),
  );
  for (const m of finished(lib)) {
    const result = matchResult(m, projection(lib, m).winnerIds ?? []);
    for (const p of result.players) {
      const data = history.get(p.id);
      if (!data) continue;
      data.played++;
      data.wins += p.outcome === 'wins' ? 1 : p.outcome === 'draws' ? 0.5 : 0;
    }
    for (const team of m.teamsSnapshot) {
      const selected = team.playerIds.filter((id) => history.has(id));
      for (const id of selected) {
        const pairs = history.get(id)!.pairs;
        for (const other of selected)
          if (other !== id) pairs.set(other, (pairs.get(other) ?? 0) + 1);
      }
    }
  }
  const power = (id: string) => history.get(id)!.wins / history.get(id)!.played;
  const sorted = members.slice().sort((a, b) => power(b) - power(a));
  const target = members.reduce((total, id) => total + power(id), 0) / members.length;
  const cost = (group: string[]) => {
    const mean = group.reduce((sum, id) => sum + power(id), 0) / group.length;
    let repeat = 0;
    for (const a of group)
      for (const b of group) repeat += Math.min(5, history.get(a)!.pairs.get(b) ?? 0);
    return (mean - target) ** 2 + (0.006 * repeat) / group.length;
  };
  const groups = Array.from({ length: count }, () => [] as string[]);
  sorted.forEach((id, i) =>
    groups[Math.floor(i / count) % 2 ? count - 1 - (i % count) : i % count]!.push(id),
  );
  // Exchanges preserve balanced team sizes. Bound the work on a phone.
  for (let pass = 0; pass < 4; pass++) {
    let improved = false;
    for (let i = 0; i < count; i++)
      for (let j = i + 1; j < count; j++) {
        const left = groups[i]!,
          right = groups[j]!;
        let current = cost(left) + cost(right);
        for (let a = 0; a < left.length; a++)
          for (let b = 0; b < right.length; b++) {
            const swap = () => {
              const p = left[a]!;
              left[a] = right[b]!;
              right[b] = p;
            };
            swap();
            const value = cost(left) + cost(right);
            if (value < current - 1e-8) {
              improved = true;
              current = value;
            } else swap();
          }
      }
    if (!improved) break;
  }
  return groups;
}
function chart(lib: Library, id: string) {
  const m = find(tables(lib).matches, id);
  const game = createGame(m.rulesSnapshot, m.settingsSnapshot.dartsMatch);
  const config = game.validateConfig(matchEngineConfig(m));
  const events = eventIndex(lib);
  const seconds = activeSeconds(lib, m, events.get(id));
  const typical = observed(lib, events).find((g) => g.id === catalogGameId(m.rulesSnapshot));
  const average = (typical?.minutes ?? 30) * 60;
  let state = game.initialState(config);
  const slots = scoreSlots(journal(lib, m).audit).flatMap((s) => (s.command ? [s.command] : []));
  const marks =
    m.rulesSnapshot.definition.engine === 'cricket' && !m.rulesSnapshot.definition.points;
  const value = (id: string) => {
    if (!marks) {
      const total = state.totals[id];
      validateRecord(total !== undefined);
      return total;
    }
    const leg = ('legState' in state ? (state as DartsMatchState).legState : state) as CricketState;
    return leg.marks[id]!.reduce((sum, n) => sum + n, 0);
  };
  const names = sides(m);
  const lines = names.map(({ id, name }, index) => ({
    id,
    name: names.some((p) => p.name === name && p.id !== id) ? name + ' · ' + (index + 1) : name,
    values: [value(id)],
  }));
  const turns = [0],
    changes: { turn: number; name: string }[] = [];
  const stride = Math.max(1, Math.ceil(slots.length / 240));
  let leader = '';
  for (const [index, c] of slots.entries()) {
    for (const item of game.decide(state, c, config)) state = game.evolve(state, item, config);
    const turn = index + 1;
    if (turn % stride === 0 || turn === slots.length) {
      turns.push(turn);
      for (const line of lines) line.values.push(value(line.id));
    }
    const best = marks ? Math.max(...lines.map((l) => value(l.id))) : undefined;
    const first =
      best !== undefined
        ? lines.filter((l) => value(l.id) === best).map((l) => ({ ownerId: l.id }))
        : game.getView(state, config).ranking.filter((row) => row.rank === 1);
    if (first.length === 1 && first[0]!.ownerId !== leader) {
      const next = first[0]!.ownerId;
      if (leader) changes.push({ turn, name: lines.find((row) => row.id === next)!.name });
      leader = next;
    }
  }
  return {
    turns,
    lines,
    changes: changes.slice(-20),
    marks,
    changeCount: changes.length,
    seconds,
    average,
    remaining:
      m.status === 'finished' || m.status === 'cancelled'
        ? undefined
        : Math.max(0, average - seconds),
    samples: typical?.samples ?? 0,
  };
}

function recap(lib: Library, id: string) {
  const event = find(lib.data.competitions ?? [], id);
  validateRecord(event.format === 'night');
  const matches = new Map(tables(lib).matches.map((m) => [m.id, m]));
  const events = eventIndex(lib);
  let seconds = 0;
  const results = event.matchIds.map((key) => {
    const match = matches.get(key)!;
    if (match.status === 'finished') seconds += activeSeconds(lib, match, events.get(key));
    return {
      match,
      projection: projection(lib, match),
      ranks: places(lib, match, events.get(key)),
    };
  });
  const { table } = competitionProgress(event, results);
  const best = Math.max(...table.map((row) => row.wins));
  const top = best ? table.filter((row) => row.wins === best).map((row) => row.name) : [];
  const played = results.filter((r) => r.match.status === 'finished');
  const overall = new Map<string, { score: number; gap: number }>();
  let leader = 0,
    comeback = 0,
    player = '';
  for (const { ranks } of played) {
    const previousLead = leader;
    for (const [key, place] of ranks) {
      const row = overall.get(key) ?? { score: 0, gap: 0 };
      row.gap = Math.max(row.gap, previousLead - row.score);
      row.score += Math.max(0, ranks.size - place);
      overall.set(key, row);
      leader = Math.max(leader, row.score);
    }
    for (const [key, { score, gap }] of overall) {
      if (score === leader && gap > comeback) {
        comeback = gap;
        player = find(event.members, key).name;
      }
    }
  }
  return { count: played.length, seconds, top, player, comeback };
}

export function insights(lib: Library, req: Request) {
  switch (req.action) {
    case 'previewMerge':
      return { merge: previewMerge(lib, req.id ?? '', req.owner ?? '') };
    case 'personal':
      return { personal: personal(lib, req.id ?? '', req.matchId) };
    case 'season':
      return { season: season(lib, req) };
    case 'chart':
      return { chart: chart(lib, req.id ?? '') };
    case 'recap':
      return { recap: recap(lib, req.id ?? '') };
    case 'suggest': {
      participants(lib, req.members ?? [], req.teams === true);
      const minutes = req.minutes ?? 60;
      validateRecord(Number.isSafeInteger(minutes) && minutes > 0 && minutes <= 1440);
      return { suggestions: suggestions(lib, req.members!, req.teams === true, minutes) };
    }
    case 'balance': {
      participants(lib, req.members ?? [], false);
      return { groups: balance(lib, req.members!, req.count ?? 2) };
    }
    default:
      throw new Error('Unsupported report');
  }
}
