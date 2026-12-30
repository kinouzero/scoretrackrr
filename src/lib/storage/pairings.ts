// Fix one seed while rotating the others. The empty slot is a rotating bye.
export function* partnerRounds(ids: string[], balancedOpeners = false) {
  const ring = ids.length % 2 ? [...ids, ''] : ids.slice();
  const seeds = new Map(ids.map((id, i) => [id, i]));
  for (let round = 1; round < ring.length; round++) {
    const pairs: string[][] = [];
    let bye: string | undefined;
    for (let i = 0; i < ring.length / 2; i++) {
      const a = ring[i]!,
        b = ring[ring.length - 1 - i]!;
      if (!a || !b) bye = a || b;
      else {
        // Each seed opens against the preceding half of the circle. With an even
        // draw, opposite seeds meet once and only one gets an extra opening.
        const first = balancedOpeners
          ? (seeds.get(a)! - seeds.get(b)! + ids.length) % ids.length <= ids.length / 2
          : (round + i) % 2;
        pairs.push(first ? [a, b] : [b, a]);
      }
    }
    yield { round, pairs, bye };
    ring.splice(1, 0, ring.pop()!);
  }
}

// In a mêlée the opening side is a whole pair. Preserve the order within
// each partnership, including on replay of older draws.
export function* meleeRounds(ids: string[], balancedOpeners = false) {
  const first = ids.length % 2 ? 2 : 1;
  const last = first + ids.length - 2;
  for (const day of partnerRounds(ids)) {
    // The second pair sweeps over every rotating seed twice. Give the fixed
    // seed its first and last playable rounds instead. On its bye, the second
    // available pair covers the two starts lost to the empty slot.
    // At four, a second fixed start would leave one player with none.
    const fixedOpens = day.round === first || (ids.length > 4 && day.round === last);
    if (balancedOpeners && !fixedOpens) {
      const { pairs } = day;
      [pairs[0], pairs[1]] = [pairs[1]!, pairs[0]!];
    }
    yield day;
  }
}

// A cycle covers every pair exactly once. Round numbers keep increasing between cycles.
export function* championshipDays(
  ids: string[],
  cycle: number,
  cycles = 1,
  balancedOpeners = false,
) {
  const days = [...partnerRounds(ids, balancedOpeners)];
  for (let index = cycle; index < cycle + cycles; index++) {
    for (const { round, pairs, bye } of days) {
      yield {
        round: index * days.length + round,
        pairs: index % 2 ? pairs.map((pair) => [...pair].reverse()) : pairs,
        bye,
      };
    }
  }
}

// Freeze a complete round before accepting its first result. With at most 16
// seeds a bit mask suffices to find the lowest-cost pairing without greedy rematches.
export function swissRound(
  ranking: { id: string; points: number }[],
  opponents: Map<string, Set<string>>,
  rests: Set<string>,
) {
  const seeds = ranking.slice();
  let bye: string | undefined;
  if (seeds.length % 2) {
    let i = seeds.length - 1;
    while (i > 0 && rests.has(seeds[i]!.id)) i--;
    bye = seeds.splice(i, 1)[0]!.id;
    rests.add(bye);
  }
  const memo = new Map<number, { cost: number; partner: number }>();
  function choose(mask: number): number {
    if (!mask) return 0;
    const known = memo.get(mask);
    if (known) return known.cost;
    const first = 31 - Math.clz32(mask & -mask);
    const a = seeds[first]!;
    const rest = mask ^ (1 << first);
    let cost = Infinity,
      partner = -1;
    for (let j = first + 1; j < seeds.length; j++) {
      if (!(rest & (1 << j))) continue;
      const b = seeds[j]!;
      // Repeating a fixture costs more than every possible point gap combined.
      const penalty = (opponents.get(a.id)?.has(b.id) ? 1000 : 0) + Math.abs(a.points - b.points);
      if (penalty >= cost) continue;
      const candidate = penalty + choose(rest ^ (1 << j));
      if (candidate < cost) {
        cost = candidate;
        partner = j;
        if (!cost) break;
      }
    }
    memo.set(mask, { cost, partner });
    return cost;
  }
  let mask = (1 << seeds.length) - 1;
  choose(mask);
  const pairs: string[][] = [];
  while (mask) {
    const first = 31 - Math.clz32(mask & -mask);
    const { partner } = memo.get(mask)!;
    const a = seeds[first]!.id,
      b = seeds[partner]!.id;
    pairs.push([a, b]);
    opponents.get(a)!.add(b);
    opponents.get(b)!.add(a);
    mask ^= (1 << first) | (1 << partner);
  }
  return { pairs, bye };
}
