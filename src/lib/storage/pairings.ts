// Fix one seed while rotating the others. The empty slot is a rotating bye.
export function* partnerRounds(ids: string[]) {
  const ring = ids.length % 2 ? [...ids, ''] : ids.slice();
  for (let round = 1; round < ring.length; round++) {
    const pairs: string[][] = [];
    let bye: string | undefined;
    for (let i = 0; i < ring.length / 2; i++) {
      const a = ring[i]!,
        b = ring[ring.length - 1 - i]!;
      if (!a || !b) bye = a || b;
      else pairs.push((round + i) % 2 ? [a, b] : [b, a]);
    }
    yield { round, pairs, bye };
    ring.splice(1, 0, ring.pop()!);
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
