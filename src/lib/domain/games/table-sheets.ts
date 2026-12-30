import { EngineError, type EngineState } from '../engine/types';

export const tableSheets = {
  punto: { name: 'Punto', min: 2, max: 4, target: 2 },
  cabo: { name: 'CABO', min: 2, max: 4, lowest: true, target: 101 },
  trio: { name: 'Trio', min: 3, max: 6, target: 3 },
  carcassonne: { name: 'Carcassonne', min: 2, max: 5, final: true },
  'ticket-to-ride': { name: 'Les Aventuriers du Rail', min: 2, max: 5, final: true },
  azul: { name: 'Azul', min: 2, max: 4, final: true },
  splendor: { name: 'Splendor', min: 2, max: 4, final: true },
  poker: { name: 'Poker', min: 2, max: 10 },
  'american-pool': { name: 'Billard américain', min: 2, max: 2 },
  'english-pool': { name: 'Billard anglais', min: 2, max: 2 },
  snooker: { name: 'Snooker', min: 2, max: 2 },
} as const;

export type TableSheetId = keyof typeof tableSheets;
export function isTableSheet(id: string): id is TableSheetId {
  return Object.hasOwn(tableSheets, id);
}

export const maxChips = 1_000_000_000;
type Scores = Readonly<Record<string, number>>;
export type SheetState = EngineState & { resets?: number; tieBreak?: Scores };

// Higher values always win the tie. Replay reconstructs the criteria from the last hand.
export const tieBreakBounds = new Map<string, [number, number]>([
  ['azul', [0, 5]],
  ['cabo', [-10_000, 0]],
  ['splendor', [-90, 0]],
  ['ticket-to-ride', [0, 61]],
]);

function requireScore(valid: boolean) {
  if (!valid) throw new EngineError('invalid_command');
}
function within(value: number, min: number, max: number) {
  return Number.isInteger(value) && value >= min && value <= max;
}
export function frameWinner(a: number, b: number, conceded: number) {
  requireScore(within(a, 0, 999) && within(b, 0, 999) && within(conceded, -1, 1));
  if (conceded >= 0) return 1 - conceded;
  requireScore(a !== b);
  return a > b ? 0 : 1;
}

export function caboPoints(cards: number[], caller: number, special: number) {
  if (special >= 0) return cards.map((_, i) => (i === special ? 0 : 50));
  const low = Math.min(...cards);
  return cards.map((score, i) => (i !== caller ? score : score === low ? 0 : score + 10));
}

// Store tie criteria separately so a corrected score or a replay never needs a fractional bonus.
export function tableResult(
  game: TableSheetId,
  state: SheetState,
  values: Scores,
  ids: readonly string[],
): SheetState {
  const { end, round } = values;
  const points = ids.map((_, i) => values['p' + i]!);
  const totals = ids.map((id, i) => state.totals[id]! + points[i]!);
  const spec = tableSheets[game];
  const target = 'target' in spec ? spec.target : undefined;
  let finished = 'final' in spec || end === 1;
  let resets = state.resets ?? 0;
  let extra = 0;
  let tie = ids.map(() => 0);
  let instant: number | undefined;
  requireScore(end === 0 || (end === 1 && !target && !('final' in spec)));
  requireScore(
    points.every((p) =>
      within(
        p,
        game === 'ticket-to-ride' ? -999 : game === 'poker' ? -maxChips : 0,
        game === 'poker' ? maxChips : 10_000,
      ),
    ),
  );
  switch (game) {
    case 'cabo':
      for (const [i, total] of totals.entries()) {
        if (total === 100 && !(resets & (1 << i))) {
          resets |= 1 << i;
          totals[i] = 50;
        }
      }
      tie = points.map((n) => -n);
      break;
    case 'poker':
      if (end) {
        requireScore(
          state.eventCount > 0 &&
            points.every((n) => n >= 0) &&
            totals.reduce((sum, n) => sum + n, 0) === 0,
        );
      } else {
        requireScore(
          points.every((n) => n <= 0) &&
            points.filter((n) => n < 0).length === (state.eventCount ? 1 : ids.length),
        );
        requireScore(totals.reduce((sum, n) => sum - n, 0) <= maxChips);
      }
      break;
    case 'punto':
    case 'trio':
    case 'english-pool':
    case 'american-pool':
    case 'snooker': {
      const winner = points.indexOf(1);
      requireScore(winner >= 0 && points.reduce((a, b) => a + b, 0) === 1);
      if (game === 'trio') {
        extra = 1;
        requireScore(within(values.seven!, 0, 1));
        if (values.seven) instant = winner;
      }
      if (game === 'snooker') {
        extra = 3;
        requireScore(winner === frameWinner(values.s0!, values.s1!, values.conceded!));
      }
      break;
    }
    case 'azul':
    case 'splendor':
    case 'ticket-to-ride': {
      const trains = game === 'ticket-to-ride';
      extra = ids.length * (trains ? 2 : 1);
      tie = ids.map((_, i) => {
        const count = values['t' + i]!;
        requireScore(within(count, 0, game === 'azul' ? 5 : trains ? 30 : 90));
        if (!trains) return game === 'azul' ? count : -count;
        const longest = values['l' + i]!;
        requireScore(within(longest, 0, 1));
        return 2 * count + longest;
      });
      break;
    }
  }
  requireScore(Object.keys(values).length === ids.length + 2 + extra);
  finished ||= instant !== undefined || (target !== undefined && Math.max(...totals) >= target);
  const best = (game === 'cabo' ? Math.min : Math.max)(...totals);
  const leading = Math.max(...tie.filter((_, i) => totals[i] === best));
  return {
    ...(game === 'cabo' ? { resets } : {}),
    ...(finished &&
      tieBreakBounds.has(game) && {
        tieBreak: Object.fromEntries(ids.map((id, i) => [id, tie[i]!])),
      }),
    eventCount: round!,
    totals: Object.fromEntries(ids.map((id, i) => [id, totals[i]!])),
    status: finished ? 'finished' : 'in_progress',
    winnerIds: finished
      ? ids.filter((_, i) =>
          instant !== undefined ? i === instant : totals[i] === best && tie[i] === leading,
        )
      : [],
  };
}
