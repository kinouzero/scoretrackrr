import type { MatchRecord, ScoreEventRecord } from '#lib/domain/records';
import { dartsScorecard } from '#lib/domain/games/darts-stats';
import { teamPlayerAt } from '#lib/domain/team-turn';
import { journal, sides } from './matches';
import { tables, type Library } from './library';
import { eventIndex } from './playing-time';

// Row zero is a miss. Rows 1–20 are numbered beds, row 21 is the bull.
// Each column counts the observed bed, never the number of marks it scores.
export const emptyBoard = () => Array.from({ length: 22 }, () => [0, 0, 0]);
export function countHit(board: number[][], sector: number, multiplier: number) {
  const bed = board[sector === 25 ? 21 : sector]!;
  bed[multiplier - 1]!++;
}

function blank(id: string, name: string) {
  return {
    id,
    name,
    distribution: emptyBoard(),
    darts: 0,
    misses: 0,
    doubles: 0,
    triples: 0,
    opportunities: Array.from({ length: 26 }, () => ({ attempts: 0, missed: 0 })),
    bestFinish: 0,
    bestVisit: 0,
    points: 0,
    marks: 0,
    x01Visits: 0,
    cricketVisits: 0,
    pprTrend: [] as number[],
    mprTrend: [] as number[],
  };
}
type Report = ReturnType<typeof blank>;
export type GhostLeg = {
  id: string;
  name: string;
  date: string;
  leg: number;
  start: number;
  doubleOut: boolean;
  cricket: boolean;
  points: boolean;
  visits: number[][];
};
const snapshots = new WeakMap<MatchRecord, { reports: Report[]; ghosts: GhostLeg[] }>();

function contributions(lib: Library, match: MatchRecord, events?: ScoreEventRecord[]) {
  const cached = snapshots.get(match);
  if (cached) return cached;
  const stats = new Map<string, Report>();
  const rules = match.rulesSnapshot.definition;
  const cricket = rules.engine === 'cricket';
  const owners = new Map(sides(match).map((side) => [side.id, side.name]));
  const ghosts: GhostLeg[] = [];
  const leg = new Map<string, number[][]>();
  let current: number[] = [];
  let number = 0;
  dartsScorecard(match, journal(lib, match, events).audit, (dart) => {
    const teammate = teamPlayerAt(match, dart.id, dart.visitIndex);
    const id = teammate?.id ?? dart.id;
    const row = stats.get(id) ?? blank(id, teammate?.displayName ?? owners.get(id)!);
    stats.set(id, row);
    const { sector, multiplier, points, remaining } = dart;
    if (cricket) row.marks += dart.marks;
    if (cricket && sector !== undefined && multiplier !== undefined)
      current.push(sector * 10 + multiplier);
    if (points !== undefined) {
      // Cricket points depend on opponents' open sectors. Replay the exact darts.
      // X01 uses the credited total, including zero on a bust or a manual visit.
      const visits = leg.get(dart.id) ?? [];
      visits.push(cricket ? current : [points]);
      current = [];
      leg.set(dart.id, visits);
      if (dart.endOfLeg) {
        number++;
        if (visits.length <= 100)
          ghosts.push({
            id: match.id + '/' + number,
            name: owners.get(dart.id)!,
            date: match.updatedAt,
            leg: number,
            start: cricket ? 301 : Number(rules.start),
            cricket,
            points: rules.points === true,
            doubleOut: rules.doubleOut === true,
            visits,
          });
        leg.clear();
      }
      if (cricket) row.cricketVisits++;
      else {
        row.x01Visits++;
        row.points += points;
        row.bestVisit = Math.max(row.bestVisit, points);
        if (dart.endOfLeg) row.bestFinish = Math.max(row.bestFinish, points);
      }
    }
    // Visit totals do not tell us the bed or number of darts used.
    if (sector === undefined || multiplier === undefined) return;
    countHit(row.distribution, sector, multiplier);
    row.darts++;
    if (sector === 0) row.misses++;
    if (multiplier === 2) row.doubles++;
    if (multiplier === 3) row.triples++;
    // Count opportunities, not an assertion about which target the thrower aimed for.
    if (
      !cricket &&
      rules.doubleOut === true &&
      (remaining === 50 || (remaining <= 40 && remaining % 2 === 0))
    ) {
      const bucket = row.opportunities[remaining / 2]!;
      bucket.attempts++;
      if (!dart.endOfLeg) bucket.missed++;
    }
  });
  const result = { reports: [...stats.values()], ghosts };
  snapshots.set(match, result);
  return result;
}

function mean(sum: number, count: number) {
  return count ? Math.round((sum / count) * 100) / 100 : undefined;
}

function trainingTargets(row: Report) {
  // The target of a one-dart checkout is known. For the other sectors we only
  // know where darts landed, so show the observed frequency rather than aim.
  const candidates = row.opportunities.map(({ attempts, missed }, sector) => ({
    sector,
    attempts,
    missed,
    hits: row.distribution[sector === 25 ? 21 : sector]?.reduce((sum, n) => sum + n, 0) ?? 0,
  }));
  const doubles = candidates
    .filter((t) => t.missed > 0)
    .sort((a, b) => b.missed - a.missed || a.attempts - b.attempts)
    .slice(0, 3);
  const sectors = candidates
    .slice(1, 21)
    .filter((t) => !doubles.includes(t))
    .sort((a, b) => a.hits - b.hits || b.sector - a.sector)
    .slice(0, 3);
  return [
    ...doubles.map((t) => ({ ...t, multiplier: 2 })),
    ...sectors.map((t) => ({ ...t, multiplier: 1 })),
  ];
}

function summarize(lib: Library) {
  const records = tables(lib);
  const names = new Map(
    records.players.filter((p) => !p.deletedAt).map((p) => [p.id, p.displayName]),
  );
  const matches = records.matches
    .filter((m) => m.status === 'finished' && m.rulesSnapshot.gameId === 'darts')
    .sort((a, b) => a.updatedAt.localeCompare(b.updatedAt));
  const index = new Map<string, Report>();
  const ghosts: GhostLeg[] = [];
  const events = matches.some((m) => !snapshots.has(m)) ? eventIndex(lib) : undefined;
  for (const match of matches) {
    const snapshot = contributions(lib, match, events?.get(match.id));
    ghosts.push(...snapshot.ghosts);
    for (const delta of snapshot.reports) {
      const row = index.get(delta.id) ?? blank(delta.id, names.get(delta.id) ?? delta.name);
      index.set(delta.id, row);
      for (const field of [
        'darts',
        'misses',
        'doubles',
        'triples',
        'points',
        'marks',
        'x01Visits',
        'cricketVisits',
      ] as const)
        row[field] += delta[field];
      row.bestVisit = Math.max(row.bestVisit, delta.bestVisit);
      row.bestFinish = Math.max(row.bestFinish, delta.bestFinish);
      delta.opportunities.forEach((value, i) => {
        row.opportunities[i]!.attempts += value.attempts;
        row.opportunities[i]!.missed += value.missed;
      });
      delta.distribution.forEach((bed, i) =>
        bed.forEach((n, j) => {
          row.distribution[i]![j]! += n;
        }),
      );
      const ppr = mean(delta.points, delta.x01Visits);
      const mpr = mean(delta.marks, delta.cricketVisits);
      if (ppr !== undefined) row.pprTrend.push(ppr);
      if (mpr !== undefined) row.mprTrend.push(mpr);
      if (row.pprTrend.length > 8) row.pprTrend.shift();
      if (row.mprTrend.length > 8) row.mprTrend.shift();
    }
  }
  const rows = [...index.values()].sort((a, b) => a.name.localeCompare(b.name));
  const reports = rows.map(
    ({ points, marks, x01Visits, cricketVisits, opportunities, ...rest }) => ({
      ...rest,
      attempts: opportunities.reduce((sum, t) => sum + t.attempts, 0),
      finishes: opportunities.reduce((sum, t) => sum + t.attempts - t.missed, 0),
      ppr: mean(points, x01Visits),
      mpr: mean(marks, cricketVisits),
    }),
  );
  const coaches = rows
    .filter((row) => row.darts > 0)
    .map((row) => ({ id: row.id, name: row.name, targets: trainingTargets(row) }));
  return { reports, coaches, ghosts: ghosts.reverse() };
}

// Each accepted library edit creates a fresh snapshot. Opening the stats,
// selecting a drill, and starting it can share the same aggregation.
const profiles = new WeakMap<Library, ReturnType<typeof summarize>>();
export function trainingProfiles(lib: Library) {
  const cached = profiles.get(lib);
  if (cached) return cached;
  const result = summarize(lib);
  profiles.set(lib, result);
  return result;
}
