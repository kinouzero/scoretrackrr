import type { MatchRecord, ScoreEventRecord } from '#lib/domain/records';
import { journal } from './match-actions';
import { catalogGameId, gameCatalog } from '#lib/domain/games/catalog';
import { gameLineup } from '#lib/domain/games/lineup';
import { teamMembers, tables, type Library } from './library';

// Estimates other than the 30-minute default, until the first observed duration.
const baseline: Partial<Record<string, number>> = {
  '421': 15,
  'seven-wonders': 40,
  'american-pool': 20,
  'english-pool': 20,
  'ticket-to-ride': 60,
  azul: 35,
  belote: 45,
  cabo: 20,
  carcassonne: 45,
  punto: 15,
  poker: 90,
  snooker: 45,
  trio: 15,
  cricket: 25,
  darts: 20,
  dominoes: 25,
  'flip-7': 20,
  petanque: 40,
  qwixx: 15,
  rummy: 45,
  scrabble: 60,
  'skull-king': 45,
  tarot: 45,
  uno: 20,
};
const completed = new WeakMap<MatchRecord, number>();

export function activeSeconds(lib: Library, match: MatchRecord, events: ScoreEventRecord[] = []) {
  const prior = completed.get(match);
  if (prior !== undefined) return prior;
  let start: number | undefined,
    total = 0;
  // Only edits can reopen a finished result. Reuse replay transitions in that case.
  const audit = events.some((row) => row.supersedesId !== undefined)
    ? journal(lib, match, events).audit
    : undefined;
  for (const [i, event] of events.entries()) {
    const stamp = Date.parse(event.timestamp);
    const kind = (event.payload.action as { type: string }).type;
    const running = audit
      ? audit[i]?.running
      : kind === 'start' || kind === 'resume'
        ? true
        : kind === 'pause' ||
            kind === 'cancel' ||
            (i === events.length - 1 && match.status === 'finished')
          ? false
          : undefined;
    if (running === true) start = stamp;
    if (running === false && start !== undefined) {
      total += Math.max(0, stamp - start);
      start = undefined;
    }
  }
  if (start !== undefined) total += Math.max(0, Date.now() - start);
  const seconds = Math.round(total / 1000);
  if (match.status === 'finished') completed.set(match, seconds);
  return seconds;
}
export function eventIndex(lib: Library) {
  const map = new Map<string, ScoreEventRecord[]>();
  for (const e of tables(lib).scoreEvents) {
    const rows = map.get(e.matchId) ?? [];
    rows.push(e);
    map.set(e.matchId, rows);
  }
  for (const events of map.values()) events.sort((a, b) => a.sequence - b.sequence);
  return map;
}
export function observed(lib: Library, events: ReturnType<typeof eventIndex>) {
  const byGame = new Map<string, { seconds: number; count: number; last: number }>();
  for (const m of tables(lib).matches) {
    if (m.status !== 'finished') continue;
    const game = catalogGameId(m.rulesSnapshot);
    const item = byGame.get(game) ?? { seconds: 0, count: 0, last: 0 };
    const seconds = activeSeconds(lib, m, events.get(m.id));
    if (seconds >= 60) {
      item.seconds += seconds;
      item.count++;
    }
    item.last = Math.max(item.last, Date.parse(m.createdAt));
    byGame.set(game, item);
  }
  return gameCatalog.map(({ id }) => {
    const item = byGame.get(id);
    return {
      id,
      samples: item?.count ?? 0,
      minutes: item?.count ? Math.round(item.seconds / (60 * item.count)) : (baseline[id] ?? 30),
      last: item?.last ?? 0,
    };
  });
}

export function suggestions(lib: Library, participants: string[], teams: boolean, minutes: number) {
  const rows = tables(lib);
  const selected = teams
    ? rows.teams.filter((t) => participants.includes(t.id))
    : rows.players.filter((p) => participants.includes(p.id));
  const sizes = teams
    ? rows.teams.filter((t) => participants.includes(t.id)).map((t) => teamMembers(t).length)
    : [];
  const count = selected.length;
  const favorites = new Set(rows.games.filter((g) => g.favorite).map((g) => g.id));
  return observed(lib, eventIndex(lib))
    .filter((g) => {
      const layout = gameLineup(g.id);
      if (
        count < layout.min ||
        count > layout.max ||
        layout.teams === (teams ? 'none' : 'only') ||
        g.minutes > minutes
      )
        return false;
      if (g.id === 'belote' && sizes.some((s) => s !== 2)) return false;
      if (
        g.id === 'times-up' &&
        (sizes.some((s) => s < 2) || sizes.reduce((a, b) => a + b, 0) > 12)
      )
        return false;
      return true;
    })
    .sort(
      (a, b) =>
        Number(favorites.has(b.id)) - Number(favorites.has(a.id)) ||
        a.last - b.last ||
        a.minutes - b.minutes,
    );
}
