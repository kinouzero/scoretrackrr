import { EngineError } from '../engine/types';
import { scoringDarts } from './dartboard';

export interface CheckoutDart {
  readonly sector: number;
  readonly multiplier: number;
}

const finishingDoubles = scoringDarts.filter((dart) => dart.multiplier === 2);
const choices = (length: number, doubleOut: boolean) =>
  length === 1 && doubleOut ? finishingDoubles : scoringDarts;

// Count exact-length finishes once. Equal scores from different beds stay distinct.
function finishCounts(doubleOut: boolean) {
  const counts = [new Uint32Array([1])];
  for (let length = 1; length <= 3; length++) {
    const row = new Uint32Array(60 * length + 1);
    const previous = counts[length - 1]!;
    for (const { sector, multiplier } of choices(length, doubleOut)) {
      const score = sector * multiplier;
      for (let rest = 0; rest < previous.length; rest++) row[score + rest]! += previous[rest]!;
    }
    counts.push(row);
  }
  return counts;
}

const straight = finishCounts(false);
const doubles = finishCounts(true);

export function x01CheckoutPage(
  remaining: number,
  dartsLeft: number,
  doubleOut: boolean,
  offset: number,
  limit: number,
) {
  if (
    !Number.isSafeInteger(remaining) ||
    remaining < 0 ||
    remaining > 701 ||
    !Number.isInteger(dartsLeft) ||
    dartsLeft < 0 ||
    dartsLeft > 3 ||
    typeof doubleOut !== 'boolean' ||
    !Number.isSafeInteger(offset) ||
    offset < 0 ||
    !Number.isSafeInteger(limit) ||
    limit < 1
  )
    throw new EngineError('invalid_config');
  const counts = doubleOut ? doubles : straight;
  const routes: (readonly CheckoutDart[])[] = [];
  const path: CheckoutDart[] = [];
  let total = 0;
  let skip = offset;
  // Skip whole prefixes when paging. Only copy routes that will be displayed.
  function visit(left: number, length: number) {
    for (const dart of choices(length, doubleOut)) {
      const next = left - dart.sector * dart.multiplier;
      const count = counts[length - 1]![next] ?? 0;
      if (skip >= count) {
        skip -= count;
        continue;
      }
      path.push(dart);
      if (length === 1) routes.push(Object.freeze([...path]));
      else visit(next, length - 1);
      path.pop();
      if (routes.length === limit) return;
    }
  }
  for (let length = 1; length <= dartsLeft; length++) {
    const count = counts[length]![remaining] ?? 0;
    total += count;
    if (skip >= count) skip -= count;
    else if (routes.length < limit) visit(remaining, length);
  }
  return { total, routes: Object.freeze(routes) };
}

export function x01Checkouts(remaining: number, dartsLeft: number, doubleOut: boolean) {
  return x01CheckoutPage(remaining, dartsLeft, doubleOut, 0, Number.MAX_SAFE_INTEGER).routes;
}
