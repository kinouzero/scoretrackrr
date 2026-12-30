import { expect, test } from 'vitest';
import { checkoutLight, cricketLight, impactLights } from '#lib/application/granboard/feedback';

test('Cricket distinguishes targets to close, score on, and ignore across opponents', () => {
  const marks = {
    a: [3, 3, 3, 3, 1, 0, 2],
    b: [0, 3, 3, 3, 3, 3, 3],
    c: [3, 3, 2, 3, 3, 3, 3],
  };
  expect([...cricketLight(marks, 'a', true).slice(14)]).toEqual([4, 4, 0, 3, 0, 3]);
  expect([...cricketLight(marks, 'a', false).slice(14)]).toEqual([4, 4, 0, 0, 0, 0]);
});

test('Cricket uses the whole ring when bull is the only useful target', () => {
  const closedNumbers = Array(6).fill(3);
  const a = [...closedNumbers, 2];
  const b = [...closedNumbers, 1];
  expect([...cricketLight({ a, b }, 'a', true)]).toEqual(Array(20).fill(4));
  a[6] = 3;
  expect([...cricketLight({ a, b }, 'a', true)]).toEqual(Array(20).fill(3));
  expect([...cricketLight({ a, b }, 'a', false)]).toEqual(Array(20).fill(0));
});

test('lights only the suggested sector or the whole ring for either bull', () => {
  const sector12 = Array(20).fill(0);
  sector12[11] = 3;
  expect([...checkoutLight(12)]).toEqual(sector12);
  expect([...checkoutLight(25)]).toEqual(Array(20).fill(3));
});

test('rotates green, yellow and red through the physical neighbors of a double', () => {
  const frames = impactLights({ sector: 20, multiplier: 2 }, 'hit');
  expect(frames.map((frame) => [frame[4], frame[19], frame[0]])).toEqual([
    [4, 3, 1],
    [3, 1, 4],
    [1, 4, 3],
  ]);
  for (const frame of frames) expect(frame.filter(Boolean)).toHaveLength(3);
});

test.each([
  [5, 20, 1],
  [12, 5, 20],
  [17, 3, 19],
])('pulses both neighbors of a triple in the arc %i–%i–%i', (left, sector, right) => {
  const hit = { sector, multiplier: 3 };
  const frames = impactLights(hit, 'hit');
  expect(frames.map((frame) => frame[left - 1])).toEqual([4, 0, 3, 0, 1, 0]);
  for (const frame of frames) {
    expect(frame).toHaveLength(20);
    expect(frame[right - 1]).toBe(frame[left - 1]);
    expect(frame[sector - 1]).toBeTruthy();
    expect(frame.filter(Boolean)).toHaveLength(frame[left - 1] ? 3 : 1);
  }
  expect(frames.at(-1)![sector - 1]).toBe(4);
});

test('preserves the single-sector Cricket closure for a double that finishes an open number', () => {
  const frames = impactLights({ sector: 20, multiplier: 2 }, 'close');
  expect(frames.map((frame) => frame[19])).toEqual([4, 3, 4]);
  for (const frame of frames) expect(frame.filter(Boolean)).toHaveLength(1);
});

test('keeps the triple pulses on a Cricket closure but signals an inactive number in red', () => {
  const triple = { sector: 20, multiplier: 3 };
  expect(impactLights(triple, 'close')).toEqual(impactLights(triple, 'hit'));
  expect(impactLights(triple, 'inactive')).toEqual([Uint8Array.of(...Array(19).fill(0), 1)]);
});

test('uses distinct full-ring colors for bulls, a missed dart and a bust', () => {
  expect([...impactLights({ sector: 25, multiplier: 1 }, 'hit')[0]!]).toEqual(Array(20).fill(4));
  expect([...impactLights({ sector: 25, multiplier: 2 }, 'hit')[0]!]).toEqual([
    31, 0, 220, 0, 0, 60, 255, 0, 220, 0, 2, 0, 20, 2, 0, 1,
  ]);
  expect([...impactLights({ sector: 0, multiplier: 1 }, 'hit')[0]!]).toEqual(Array(20).fill(1));
  expect([...impactLights({ sector: 25, multiplier: 2 }, 'bust')[0]!]).toEqual(Array(20).fill(6));
});

test.each(['legWin', 'win'] as const)('rotates colors around the ring on %s', (outcome) => {
  const frames = impactLights({ sector: 25, multiplier: 2 }, outcome);
  expect(new Set(frames.map((frame) => frame.join(','))).size).toBe(7);
  for (const frame of frames.slice(0, -1)) {
    expect(frame.filter(Boolean)).toHaveLength(20);
    expect(new Set(frame).size).toBe(6);
  }
  expect([...frames.at(-1)!]).toEqual(Array(20).fill(0));
});
