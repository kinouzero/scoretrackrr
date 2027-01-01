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
import { append, journal, revisions, sides } from './matches';
import { eventIndex } from './playing-time';
import { commands } from './games';
import { scorecard } from './board';
import { record } from './fields';
import { pendingFor, tables, type Library } from './library';

type Visit = {
  id: string;
  locked: boolean;
  physical?: boolean;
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
// A screen change or a released table does not acknowledge the physical button.
export function rememberVisit(lib: Library, visit: Visit, match: MatchRecord) {
  if (match.status === 'finished' || match.status === 'cancelled') {
    lib.handoffs.delete(match.id);
  } else if (visit.id === match.id) {
    if (visit.locked && visit.owner)
      lib.handoffs.set(match.id, { id: match.id, owner: visit.owner });
    else lib.handoffs.delete(match.id);
  }
}

function completedVisit({ leg, view }: ReturnType<typeof current>, owner: string) {
  if (leg.dartsUsed) return false;
  const last = scoreSlots(view.audit)
    .reverse()
    .find((slot) => slot.command)?.command;
  return last?.ownerId === owner && last.values.sector !== undefined;
}

// A real board remains in use even when undo or a reconnection lands between
// visits. A correction can reopen a bust, or close the visit without a new hit.
export function revisedVisit(
  lib: Library,
  match: MatchRecord,
  previous: Visit,
  edit: 'undo' | 'correct',
) {
  const next = resetVisit(match.id);
  if (previous.id !== match.id || !previous.physical) return next;
  next.physical = true;
  const state = current(lib, match);
  if (edit === 'correct' && previous.owner && completedVisit(state, previous.owner)) {
    next.owner = previous.owner;
    next.locked = true;
  } else if (state.leg.dartsUsed) next.owner = state.owner;
  return next;
}

// Only this device knows whether its board is waiting. A remote turn may end
// with the same thrower, so compare scoring revisions as well as the owner.
export function restoreVisits(lib: Library, previous?: Library) {
  if (!lib.handoffs.size) return;
  const markers = lib.handoffs;
  lib.handoffs = new Map();
  const events = eventIndex(lib);
  const before = new Map<string, string>();
  if (previous) {
    for (const match of tables(previous).matches) {
      if (markers.has(match.id))
        before.set(match.id, revisions(match, journal(previous, match)).draftRevision);
    }
  }
  for (const m of tables(lib).matches) {
    const marker = markers.get(m.id);
    if (
      !marker ||
      m.rulesSnapshot.gameId !== 'darts' ||
      !['in_progress', 'paused'].includes(m.status)
    )
      continue;
    const view = journal(lib, m, events.get(m.id));
    if (previous && before.get(m.id) !== revisions(m, view).draftRevision) continue;
    if (completedVisit(current(lib, m), marker.owner)) lib.handoffs.set(m.id, marker);
  }
}
export function releaseVisit(lib: Library, match: MatchRecord) {
  validateRecord(!!pendingFor(lib, match.id) && current(lib, match).leg.status === 'in_progress');
  return resetVisit(match.id);
}
function suggestion(m: MatchRecord, { leg, owner }: ReturnType<typeof current>) {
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
  let turnChanged = false;
  const boardWrites: number[][] = [];
  const illuminated = () => {
    const state = current(lib, m);
    // Reconnecting mid-visit must also restore the thrower for touch corrections.
    if (state.leg.dartsUsed) visit = { ...visit, owner: state.owner };
    boardWrites.push(Array.from(suggestion(m, state) ?? readyLight()));
  };
  const dart = (hit: BoardHit) => {
    if (visit.locked) return;
    const { leg, owner, view } = current(lib, m);
    if (leg.status === 'finished') return;
    // Restore partial visits from accepted darts after an undo, relaunch or manual input.
    progress ??= leg.dartsUsed ? scorecard(m, view) : { darts: [], visitMarks: 0 };
    m = append(lib, m, [record(owner, { sector: hit.sector, multiplier: hit.multiplier })]);
    const state = current(lib, m);
    const after = state.leg;
    if (after.status === 'finished') turnChanged = false;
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
      const guide = suggestion(m, state);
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
        // A button and the next throw can arrive in the same notification.
        turnChanged = leg.status === 'in_progress';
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
        visit = { ...resetVisit(m.id), lastButton: now, physical: visit.physical };
        boardWrites.length = 0;
        sound = 'next';
        illuminated();
      } else {
        const hit = decodeHit(text);
        if (hit) dart(hit);
      }
    }
  }
  return { match: m, visit, boardWrites, sound, turnChanged };
}
