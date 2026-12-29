import { describe, expect, it } from 'vitest';
import { createCameraAnalyzer } from '../../src/native/optics';

const width = 320,
  height = 240;
function image(value: (x: number, y: number) => number) {
  return {
    width,
    height,
    gray: Buffer.from(
      Array.from({ length: width * height }, (_, i) => value(i % width, Math.floor(i / width))),
    ).toString('base64'),
  };
}
function camera() {
  const analyze = createCameraAnalyzer();
  return (params: Record<string, unknown>) => JSON.parse(analyze(JSON.stringify(params)));
}
const point = (x: number, y: number) => ({ x: x / width, y: y / height });
const paper = (dx = 0) =>
  image((x, y) => (x >= 80 + dx && x <= 185 + dx && y >= 33 && y <= 182 ? 230 : 40));

describe('camera dice, no image persistence', () => {
  it.each([false, true])('reads all six faces on a contrasting mat, inverted %s', (invert) => {
    const dice = [
      [[0, 0]],
      [
        [-17, -17],
        [17, 17],
      ],
      [
        [-17, -17],
        [0, 0],
        [17, 17],
      ],
      [
        [-17, -17],
        [17, 17],
        [-17, 17],
        [17, -17],
      ],
      [
        [-17, -17],
        [17, 17],
        [-17, 17],
        [17, -17],
        [0, 0],
      ],
      [
        [-17, -17],
        [17, 17],
        [-17, 17],
        [17, -17],
        [-17, 0],
        [17, 0],
      ],
    ];
    const frame = image((x, y) => {
      const u = (x % 100) - 60,
        v = (y % 120) - 60;
      const shape = dice[Math.floor(x / 100) * 2 + Math.floor(y / 120)];
      const white =
        shape &&
        Math.abs(u) <= 34 &&
        Math.abs(v) <= 34 &&
        !shape.some(([a, b]) => Math.hypot(u - a!, v - b!) <= 6);
      return Boolean(white) !== invert ? 212 + (x % 12) : 17 + (y % 9);
    });
    const result = camera()({ mode: 'dice', ...frame });
    expect(result.dice.map((die: { value: number }) => die.value)).toEqual([1, 2, 3, 4, 5, 6]);
    expect(result.dice[1].labelY).toBeLessThan((180 - 34) / height);
    expect(result).not.toHaveProperty('gray');
  });
  it('ignores a clipped die and a flat image, limits frame sizes', () => {
    const run = camera();
    const clipped = image((x, y) =>
      x < 80 && y > 50 && y < 130 && Math.hypot(x - 40, y - 90) > 7 ? 210 : 29,
    );
    expect(run({ mode: 'dice', ...clipped }).dice).toEqual([]);
    expect(run({ mode: 'dice', ...image(() => 51) }).dice).toEqual([]);
    expect(run({ mode: 'paper', gray: '!', width: 50000, height: 50000 }).corners).toEqual([]);
  });

  it('rejects off-center, clustered and asymmetric marks instead of counting arbitrary holes', () => {
    const frame = image((x, y) => {
      const u = (x % 100) - 50,
        v = y - 100;
      const dots = [
        [[-20, -20]],
        [
          [-15, -15],
          [-15, 15],
        ],
        [
          [-16, -16],
          [0, 0],
          [16, -16],
          [0, 16],
        ],
      ][Math.floor(x / 100)];
      return dots &&
        Math.abs(u) <= 35 &&
        Math.abs(v) <= 35 &&
        !dots.some(([a, b]) => Math.hypot(u - a!, v - b!) <= 6)
        ? 212
        : 17;
    });
    expect(camera()({ mode: 'dice', ...frame }).dice).toEqual([]);
  });

  it('allows rotated and slightly tilted dice', () => {
    const frame = image((x, y) => {
      const a = x - 100,
        b = y - 120;
      const u = 0.8 * a + 0.6 * b,
        v = 1.15 * (0.8 * b - 0.6 * a);
      return Math.abs(u) <= 35 &&
        Math.abs(v) <= 35 &&
        Math.hypot(Math.abs(u) - 18, Math.min(Math.abs(v), Math.abs(Math.abs(v) - 18))) > 6
        ? 215
        : 40;
    });
    expect(camera()({ mode: 'dice', ...frame }).dice).toMatchObject([{ value: 6 }]);
  });

  it('keeps the die number visible for a die next to the top edge', () => {
    const frame = image((x, y) =>
      Math.abs(x - 90) <= 35 && Math.abs(y - 39) <= 35 && Math.hypot(x - 90, y - 39) > 6 ? 215 : 40,
    );
    const { dice } = camera()({ mode: 'dice', ...frame });
    expect(dice[0].labelY).toBeGreaterThan(74 / height);
    expect(dice[0].labelY).toBeLessThan(1);
  });
});

describe('A4 homography', () => {
  it('tracks a stationary ground anchor through camera motion, hiding an untracked overlay', () => {
    const run = camera();
    const { corners } = run({ mode: 'paper', ...paper(0) });
    expect(corners).toHaveLength(4);
    run({ mode: 'tap', corners, point: point(75, 120) });
    const result = run({ mode: 'tap', corners, point: point(225, 120) });
    expect(result.distances[0]).toBeCloseTo(30);
    expect(run({ mode: 'paper', ...image(() => 0) }).distances).toEqual([]);
    const moved = run({ mode: 'paper', ...paper(25) });
    expect(moved.pins[0].x).toBeCloseTo(100 / width);
    expect(moved.distances[0]).toBeCloseTo(30);
    expect(run({ mode: 'reset', corners }).pins).toEqual([]);
  });
  it.each(['manual', 'lost'])('drops old markers after %s recalibration', (reason) => {
    const run = camera();
    const { corners } = run({ mode: 'paper', ...paper() });
    for (const x of [80, 160, 240]) run({ mode: 'tap', corners, point: point(x, 120) });
    const blank = image(() => 32);
    let result = run({ mode: 'paper', ...blank });
    if (reason === 'manual') {
      for (const corner of corners)
        result = run({ mode: 'tap', corners: result.corners, point: corner });
    } else {
      for (let i = 0; i < 5; i++) run({ mode: 'paper', ...blank });
      result = run({ mode: 'paper', ...paper() });
    }
    expect(result.corners).toHaveLength(4);
    expect(result).toMatchObject({ pins: [], distances: [], invalid: false });
    expect(run({ mode: 'tap', corners: result.corners, point: point(80, 120) }).pins).toHaveLength(
      1,
    );
  });
  it('uses the frame aspect when checking the short edge in either winding', () => {
    const run = camera();
    const { corners } = run({ mode: 'paper', ...paper() });
    for (const points of [corners, [...corners].reverse(), corners.slice(1).concat(corners[0])]) {
      let r = run({ mode: 'manual' });
      for (const p of points) r = run({ mode: 'tap', corners: r.corners, point: p });
      expect(r.invalid).toBe(points[0] === corners[1]);
    }
    // In a landscape frame this A4 sheet looks taller than wide in normalized coordinates.
    const wide = run({
      mode: 'paper',
      ...image((x, y) => (x >= 60 && x <= 192 && y >= 33 && y <= 145 ? 230 : 40)),
    });
    expect(wide.corners).toHaveLength(4);
    expect(run({ mode: 'tap', corners: wide.corners, point: point(90, 90) }).pins).toHaveLength(1);
  });
  it('rejects a point beyond the projected horizon even if its coordinates are finite', () => {
    const run = camera();
    let r = run({ mode: 'manual' });
    for (const [u, v] of [
      [0, 0],
      [1, 0],
      [1, 1],
      [0, 1],
    ] as const) {
      r = run({
        mode: 'tap',
        corners: r.corners,
        point: {
          x: (0.4 + 0.18 * u + 0.35 * v) / (1 + 0.7 * v),
          y: (0.19 + 0.525 * v) / (1 + 0.7 * v),
        },
      });
    }
    expect(r.corners).toHaveLength(4);
    expect(run({ mode: 'tap', corners: r.corners, point: { x: 0.5, y: 0.93 } })).toMatchObject({
      invalid: true,
      pins: [],
      distances: [],
    });
  });
  it('maps a perspective reference including points outside the page', () => {
    const run = camera();
    const projected = (u: number, v: number) => ({
      x: (0.4 + 0.32 * u) / (1 + 0.2 * v),
      y: (0.2 + 0.5 * v) / (1 + 0.2 * v),
    });
    let r = run({ mode: 'manual' });
    for (const p of [
      projected(0, 0),
      projected(1, 0),
      projected(1, 1),
      projected(0, 1),
      projected(-0.2, 0),
      projected(0.8, 0),
      projected(-0.2, 1),
    ]) {
      r = run({ mode: 'tap', corners: r.corners, point: p });
    }
    expect(r.distances[0]).toBeCloseTo(21);
    expect(r.distances[1]).toBeCloseTo(29.7);
    expect(r.pins[2].x).toBeCloseTo(projected(-0.2, 1).x);
  });
  it('refuses crossed, flat and tiny calibration shapes', () => {
    const run = camera();
    for (const points of [
      [
        [10, 10],
        [40, 10],
        [10, 100],
        [40, 100],
      ],
      [
        [1, 1],
        [2, 1],
        [2, 2],
        [1, 2],
      ],
      [
        [0, 0],
        [20, 20],
        [40, 40],
        [50, 50],
      ],
    ]) {
      let r = run({ mode: 'manual' });
      for (const [x, y] of points)
        r = run({ mode: 'tap', corners: r.corners, point: point(x!, y!) });
      expect(r).toMatchObject({ invalid: true, pins: [], corners: [], distances: [] });
    }
  });
});

it('discards malformed base64 and cannot reuse the previous frame', () => {
  const run = camera();
  const frame = paper();
  expect(run({ mode: 'paper', ...frame }).corners).toHaveLength(4);
  for (const gray of [
    undefined,
    frame.gray.slice(2),
    '!' + frame.gray.slice(1),
    '😀' + frame.gray.slice(2),
  ]) {
    expect(run({ mode: 'paper', width, height, gray })).toMatchObject({
      corners: [],
      pins: [],
      distances: [],
    });
  }
});

it('rejects blank dice and unrelated holes of inconsistent sizes or on a straight line', () => {
  const frame = image((x, y) => {
    const u = (x % 100) - 50,
      v = y - 100;
    const marks = [
      [],
      [
        [-16, -16, 4],
        [16, 16, 9],
      ],
      [
        [-24, 0, 4],
        [-12, 0, 4],
        [12, 0, 4],
        [24, 0, 4],
      ],
    ][Math.floor(x / 100)];
    return marks &&
      Math.abs(u) <= 35 &&
      Math.abs(v) <= 35 &&
      !marks.some(([a, b, r]) => Math.hypot(u - a!, v - b!) <= r!)
      ? 220
      : 22;
  });
  expect(camera()({ mode: 'dice', ...frame }).dice).toEqual([]);
});

it('ignores small features, nonrectangular shapes and square pages when tracking an A4 reference', () => {
  const frame = image((x, y) =>
    Math.hypot(x - 70, y - 100) <= 50 ||
    (x >= 155 && x <= 235 && y >= 60 && y <= 140) ||
    (x > 265 && x < 285 && y > 65 && y < 85)
      ? 220
      : 30,
  );
  expect(camera()({ mode: 'paper', ...frame }).corners).toEqual([]);
});

it('caps measurement points at three and drops projections that cross a new horizon', () => {
  const run = camera();
  const corners = [
    { x: 0.4, y: 0.4 },
    { x: 0.6, y: 0.4 },
    { x: 0.6, y: 0.7 },
    { x: 0.4, y: 0.7 },
  ];
  const tap = (x: number, y: number) => run({ mode: 'tap', corners, point: { x, y } });
  const first = tap(0.5, 0.01);
  expect(first.pins).toHaveLength(1);
  tap(0.5, 0.5);
  const full = tap(0.5, 0.6);
  expect(full.pins).toHaveLength(3);
  expect(tap(0.4, 0.6)).toEqual(full);
  const perspective = [
    { x: 0.3, y: 0.25 },
    { x: 0.7, y: 0.25 },
    { x: 0.6, y: 0.7 },
    { x: 0.4, y: 0.7 },
  ];
  expect(run({ mode: 'tap', corners: perspective, point: { x: 0.5, y: 0.4 } })).toMatchObject({
    invalid: true,
    pins: [],
    distances: [],
  });
  expect(run({ mode: 'reset' })).toMatchObject({ invalid: false, pins: [], corners: [] });
});
