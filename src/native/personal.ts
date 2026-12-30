import { lowerScoresWin } from './performance';
import { matchResult } from '#lib/domain/dashboard';
import type { MatchRecord } from '#lib/domain/records';
import { projection } from './matches';
import { tables, type Library } from './library';

// Use local calendar dates. Consecutive midnights can be 23 or 25 hours apart.
const dayNumber = (date: Date) =>
  Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) / 86400000;

interface Played {
  match: MatchRecord;
  day: number;
  year: number;
  game: string;
  win: boolean;
  points?: number;
}

function summarize(rows: Played[]) {
  let wins = 0,
    streak = 0,
    best = 0;
  const games = new Map<string, number>();
  for (const row of rows) {
    if (row.win) wins++;
    streak = row.win ? streak + 1 : 0;
    best = Math.max(best, streak);
    games.set(row.game, (games.get(row.game) ?? 0) + 1);
  }
  const favorite = [...games].sort((a, b) => b[1] - a[1])[0];
  return {
    played: rows.length,
    wins,
    streak,
    best,
    games: games.size,
    favorite: favorite?.[0],
    favoriteCount: favorite?.[1] ?? 0,
  };
}

const goals = ['finish', 'win', 'twice', 'team', 'variety'] as const;
function challenge(day: number, rows: Played[]) {
  const kind = goals[((day % goals.length) + goals.length) % goals.length]!;
  const value =
    kind === 'win'
      ? rows.filter((r) => r.win).length
      : kind === 'team'
        ? rows.filter((r) => r.match.mode === 'teams').length
        : kind === 'variety'
          ? new Set(rows.map((r) => r.game)).size
          : rows.length;
  const target = kind === 'twice' || kind === 'variety' ? 2 : 1;
  return { kind, target, progress: Math.min(value, target) };
}

function daily(rows: Played[], today: number) {
  const byDay = new Map<number, Played[]>();
  for (const row of rows) {
    if (!byDay.has(row.day)) byDay.set(row.day, []);
    byDay.get(row.day)!.push(row);
  }
  const goal = challenge(today, byDay.get(today) ?? []);
  let days = goal.progress === goal.target ? 1 : 0;
  // Yesterday's streak remains visible until today's challenge expires.
  for (let day = today - 1; byDay.has(day); day--) {
    const past = challenge(day, byDay.get(day)!);
    if (past.progress < past.target) break;
    days++;
  }
  return { ...goal, days };
}

// Different seat orders, opponents and openers do not change the point scale.
function scoringOptions(match: MatchRecord) {
  return JSON.stringify(match.settingsSnapshot, (key, value: unknown) =>
    ['engineConfig', 'firstThrowOwnerId', 'dartsCorkWinnerId', 'firstStarterId'].includes(key)
      ? undefined
      : value,
  );
}

function debrief(rows: Played[], matchId: string) {
  const index = rows.findIndex((r) => r.match.id === matchId);
  if (index < 0) return;
  const result = rows[index]!;
  const prior = rows
    .slice(0, index)
    .filter((r) => r.game === result.game && r.match.mode === result.match.mode);
  const previous = summarize(prior);
  // Only compare like-for-like scoring options. X01 points remaining are not a high score.
  const options = scoringOptions(result.match);
  const comparable = prior.filter(
    (r) =>
      r.match.gameVersionId === result.match.gameVersionId &&
      r.points != null &&
      scoringOptions(r.match) === options,
  );
  const points = result.points;
  const lower = lowerScoresWin(result.game);
  const average = comparable.length
    ? Math.round(comparable.reduce((s, r) => s + r.points!, 0) / comparable.length)
    : undefined;
  const record =
    points != null &&
    comparable.length > 0 &&
    comparable.every((r) => (lower ? points < r.points! : points > r.points!));
  const streak = result.win ? previous.streak + 1 : 0;
  return {
    previous,
    points,
    average,
    record,
    streak,
    newStreak: streak > previous.best && streak > 1,
    win: result.win,
  };
}

export function personal(lib: Library, id: string, matchId?: string, now = new Date()) {
  const today = dayNumber(now);
  const rows: Played[] = [];
  for (const match of tables(lib).matches) {
    if (match.status !== 'finished' || !match.playersSnapshot.some((p) => p.id === id)) continue;
    const { winnerIds, totals } = projection(lib, match);
    const result = matchResult(match, winnerIds ?? [], totals);
    const date = new Date(match.updatedAt);
    const game = result.gameId;
    const win = result.players.some((p) => p.id === id && p.outcome === 'wins');
    const points =
      match.mode === 'individual' && !['darts', '421'].includes(game) ? totals[id] : undefined;
    rows.push({ match, day: dayNumber(date), year: date.getFullYear(), game, win, points });
  }
  rows.sort((a, b) => a.match.updatedAt.localeCompare(b.match.updatedAt));
  if (matchId) return { debrief: debrief(rows, matchId) };
  const periods = new Map<number, Played[]>();
  for (const row of rows) {
    if (row.day > today) continue;
    if (!periods.has(row.year)) periods.set(row.year, []);
    periods.get(row.year)!.push(row);
  }
  const window = (start: number) =>
    summarize(rows.filter((r) => r.day <= start && r.day > start - 30));
  return {
    dashboard: {
      current: window(today),
      prior: window(today - 30),
      overall: summarize(rows.filter((r) => r.day <= today)),
      daily: daily(rows, today),
      years: [...periods].reverse().map(([year, items]) => ({ year, summary: summarize(items) })),
    },
  };
}
