import type { CheckoutDart } from './checkouts';
import { cricketTargets, cricketTargetStatus, type CricketState } from './cricket';
import type { X01State } from './darts';

export type DartsAward =
  'lowTon' | 'highTon' | 'ton80' | 'hatTrick' | 'threeInABed' | 'threeInTheBlack' | 'whiteHorse';

export type DartsOutcome = 'hit' | 'bust' | 'legWin' | 'win' | 'close' | 'inactive';
export type VisitProgress = { darts: readonly CheckoutDart[]; visitMarks: number };

export function visitAward(
  darts: readonly CheckoutDart[],
  points: number,
  cricketMarks?: number,
): DartsAward | undefined {
  const cricket = cricketMarks !== undefined;
  if (!cricket && points === 180) return 'ton80';
  if (darts.length === 3) {
    if (darts.every((dart) => dart.sector === 25))
      return darts.every((dart) => dart.multiplier === 2) ? 'threeInTheBlack' : 'hatTrick';
    if (cricketMarks === 9) return 'whiteHorse';
    const first = darts[0]!;
    if (
      first.multiplier === 3 &&
      darts.every((dart) => dart.multiplier === 3 && dart.sector === first.sector)
    )
      return 'threeInABed';
  }
  if (!cricket && points >= 100) return points >= 151 ? 'highTon' : 'lowTon';
}

type Leg = CricketState | X01State;

// Called only after the journal accepts the throw. A total can complete an existing visit.
export function dartsFeedback(
  before: Leg,
  after: Leg,
  owner: string,
  visit: VisitProgress,
  hit: CheckoutDart | undefined,
  matchWon: boolean,
  cricketPoints: boolean,
) {
  const darts = hit ? [...visit.darts, hit] : visit.darts;
  let visitMarks = visit.visitMarks;
  let outcome: DartsOutcome = 'hit';
  if (matchWon) outcome = 'win';
  else if (after.status === 'finished') outcome = 'legWin';
  else if ('bust' in after && after.bust) outcome = 'bust';
  else if ('marks' in before && 'marks' in after && hit?.sector) {
    const index = cricketTargets.findIndex((sector) => sector === hit.sector);
    const status = cricketTargetStatus(before.marks, owner, index, cricketPoints);
    if (!status) outcome = 'inactive';
    else if (status === 'close') {
      const now = after.marks[owner]![index]!;
      visitMarks += now - before.marks[owner]![index]!;
      if (now === 3) outcome = 'close';
    }
  }
  let award: DartsAward | undefined;
  if (!after.dartsUsed && (outcome === 'hit' || outcome === 'close')) {
    award =
      'visitStart' in before
        ? visitAward(darts, before.visitStart - after.totals[owner]!)
        : visitAward(darts, 0, visitMarks);
  }
  return { outcome, award, darts, visitMarks };
}
