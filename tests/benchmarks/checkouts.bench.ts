import { test } from 'vitest';
import { x01CheckoutPage, x01Checkouts } from '#lib/domain/games/checkouts';

const positions = [
  [40, 3, true],
  [61, 3, false],
  [87, 3, true],
  [121, 3, false],
  [50, 3, false],
  [87, 2, true],
  [170, 3, true],
  [169, 3, true],
  [301, 3, false],
] as const;

test('X01 first six checkouts across nine positions', async ({ bench }) => {
  await bench.compare(
    bench('enumerate then slice', () => {
      for (const [score, darts, double] of positions)
        x01Checkouts(score, darts, double).slice(0, 6);
    }),
    bench('first page and count', () => {
      for (const [score, darts, double] of positions) x01CheckoutPage(score, darts, double, 0, 6);
    }),
    { time: 300, warmupTime: 100, iterations: 20, warmupIterations: 10 },
  );
});
