import { restoreFeedback, feedbackKey } from '#lib/application/darts-preferences';
import { decodeHit, type BoardHit } from '#lib/application/granboard/protocol';
import {
  readyLight,
  checkoutLight,
  cricketLight,
  impactCue,
  impactLights,
} from '#lib/application/granboard/feedback';
import { x01CheckoutPage } from '#lib/domain/games/checkouts';
import { dartsFeedback, type VisitProgress } from '#lib/domain/games/darts-feedback';
import type { CricketState } from '#lib/domain/games/cricket';
import type { X01State } from '#lib/domain/games/darts';
import type { DartsMatchState } from '#lib/domain/games/darts-match';
import type { MatchRecord } from '#lib/domain/records';
import { scoreSlots } from '#lib/domain/score-slots';
import { validateRecord } from '#lib/storage/errors';
import { append, journal, sides } from './matches';
import { commands } from './games';
import { scorecard } from './board';
import { record } from './fields';
import { pendingFor, tables, type Library } from './library';

type Visit = {
  id: string;
  locked: boolean;
  owner?: string;
  lastButton?: number;
};
export function resetVisit(id = ''): Visit {
  return { id, locked: false };
}
function current(lib: Library, m: MatchRecord) {
  const view = journal(lib, m);
  const state = view.state as Partial<DartsMatchState>;
  const leg = (state.legState ?? view.state) as X01State | CricketState;
  const order = sides(m).map((p) => p.id);
  if (state.starterId && state.starterId !== order[0]) order.reverse();
  return { leg, owner: order[leg.turn]!, view };
}
// Table changes are local to the physical board. Keep the other tables' handoffs
// intact across screen changes, but never carry one into a new match.
export function rememberVisit(lib: Library, visit: Visit, match?: MatchRecord) {
  const ids = new Set(lib.data.playTables?.map((row) => row.matchId));
  const pending = visit.locked && visit.owner ? { id: visit.id, owner: visit.owner } : undefined;
  const locks =
    lib.tableChanges?.filter(
      (lock) =>
        ids.has(lock.id) &&
        lock.id !== visit.id &&
        !(lock.id === match?.id && (match.status === 'finished' || match.status === 'cancelled')),
    ) ?? [];
  if (pending && ids.has(pending.id)) {
    locks.push(pending);
    lib.pendingChange = undefined;
  } else lib.pendingChange = pending;
  lib.tableChanges = locks.length ? locks : undefined;
}

export function restoreVisit(lib: Library) {
  const pending = lib.pendingChange;
  if (!pending) return resetVisit();
  const match = tables(lib).matches.find((row) => row.id === pending.id);
  if (!match) return resetVisit();
  const { leg, view } = current(lib, match);
  // The local handoff marker must refer to the last accepted physical throw.
  const last = scoreSlots(view.audit)
    .reverse()
    .find((slot) => slot.command)?.command;
  if (leg.dartsUsed || last?.ownerId !== pending.owner || last.values.sector === undefined)
    return resetVisit();
  return { id: pending.id, owner: pending.owner, locked: true };
}
export function releaseVisit(lib: Library, match: MatchRecord) {
  validateRecord(!!pendingFor(lib, match.id) && current(lib, match).leg.status === 'in_progress');
  return resetVisit(match.id);
}
function suggestion(lib: Library, m: MatchRecord) {
  const { leg, owner } = current(lib, m);
  if (leg.status === 'finished') return;
  const rules = m.rulesSnapshot.definition;
  if ('marks' in leg) return cricketLight(leg.marks, owner, !!rules.points);
  const first = x01CheckoutPage(leg.totals[owner]!, 3 - leg.dartsUsed, !!rules.doubleOut, 0, 1)
    .routes[0]?.[0];
  return first ? checkoutLight(first.sector) : undefined;
}
// Decode notifications and preview the same effects without touching a visit or match.
export function diagnose(frame: string) {
  validateRecord(typeof frame === 'string' && frame.length > 0 && frame.length <= 256);
  const colors = new Map([
    ['OFF', 0],
    ['RED', 1],
    ['READY', 4],
    ['BLUE', 5],
  ]);
  const tokens: string[] = frame.match(/[^@\s]+@/g) ?? [];
  const hits = tokens.flatMap((token) => decodeHit(token) ?? []);
  const button = tokens.includes('BTN@');
  const hit = frame === 'TEST' || frame === 'WIN' ? { sector: 20, multiplier: 3 } : hits.at(-1);
  const color = colors.get(frame);
  const sound = frame === 'WIN' ? 'win' : hit ? impactCue(hit) : undefined;
  const boardWrites =
    color !== undefined
      ? [Array<number>(20).fill(color)]
      : hit
        ? impactLights(hit, frame === 'WIN' ? 'win' : 'hit').map((light) => Array.from(light))
        : [];
  return { hits, button, boardWrites, sound };
}
export function receive(lib: Library, match: MatchRecord, frame: string, previous: Visit) {
  validateRecord(
    match.rulesSnapshot.gameId === 'darts' &&
      match.status === 'in_progress' &&
      typeof frame === 'string' &&
      frame.length <= 256,
  );
  restoreFeedback(lib.preferences[feedbackKey]);
  let m = match;
  let visit = previous.id === m.id ? previous : resetVisit(m.id);
  let progress: VisitProgress | undefined;
  let sound: string | undefined;
  const boardWrites: number[][] = [];
  const illuminated = () => boardWrites.push(Array.from(suggestion(lib, m) ?? readyLight()));
  const dart = (hit: BoardHit) => {
    if (visit.locked) return;
    const { leg, owner, view } = current(lib, m);
    if (leg.status === 'finished') return;
    // Restore partial visits from accepted darts after an undo, relaunch or manual input.
    progress ??= leg.dartsUsed ? scorecard(m, view) : { darts: [], visitMarks: 0 };
    m = append(lib, m, [record(owner, { sector: hit.sector, multiplier: hit.multiplier })]);
    const after = current(lib, m).leg;
    const result = dartsFeedback(
      leg,
      after,
      owner,
      progress,
      hit,
      m.status === 'finished',
      !!m.rulesSnapshot.definition.points,
    );
    progress = result;
    visit = {
      id: m.id,
      owner,
      locked: !after.dartsUsed || after.status === 'finished',
    };
    sound = ['bust', 'legWin', 'win'].includes(result.outcome) ? result.outcome : impactCue(hit);
    boardWrites.push(
      ...impactLights(hit, result.award ?? result.outcome).map((f) => Array.from(f)),
    );
    if (!visit.locked) {
      const guide = suggestion(lib, m);
      if (guide) boardWrites.push(Array.from(guide));
    }
  };
  if (frame === 'READY') {
    if (!visit.locked) illuminated();
  } else {
    for (const text of frame.match(/[^@\s]+@/g) ?? []) {
      if (m.status !== 'in_progress') break;
      if (text === 'BTN@') {
        const now = Date.now();
        // Some boards send the button twice in a single notification.
        if (
          visit.lastButton !== undefined &&
          now >= visit.lastButton &&
          now - visit.lastButton < 450
        )
          continue;
        const { leg, owner, view } = current(lib, m);
        if (leg.status === 'finished') {
          m = append(lib, m, commands(m, view, 'nextLeg', {}));
        } else if (!visit.locked) {
          // A single button press is one reversible action, even with multiple misses.
          const misses = Array.from({ length: 3 - leg.dartsUsed }, () =>
            record(owner, { sector: 0, multiplier: 1 }),
          );
          m = append(lib, m, misses);
        }
        progress = undefined;
        visit = { ...resetVisit(m.id), lastButton: now };
        boardWrites.length = 0;
        sound = 'next';
        illuminated();
      } else {
        const hit = decodeHit(text);
        if (hit) dart(hit);
      }
    }
  }
  return { match: m, visit, boardWrites, sound };
}
