import type { BoardHit } from '#lib/application/granboard/protocol';
import { clockwiseSectors } from '#lib/domain/games/dartboard';
import { validateRecord } from '#lib/storage/errors';
import { tables, type Library } from './library';

export const games = ['shanghai', 'killer', 'halveIt', 'baseball'] as const;
type Game = (typeof games)[number] | 'clock';
const isGame = (mode: string): mode is Game =>
  mode === 'clock' || games.some((game) => game === mode);

// Retain just the ordered display names. An unfinished local drill must remain
// playable after a roster edit, without keeping the players' photos or emails.
export function gameRoster(lib: Library, mode: string, players?: string) {
  if (!isGame(mode)) return;
  validateRecord(players === undefined || (typeof players === 'string' && players.length <= 2048));
  const ids: unknown = JSON.parse(players || '[]');
  validateRecord(Array.isArray(ids) && ids.length <= 8 && new Set(ids).size === ids.length);
  if (mode === 'clock' && ids.length < 2) return;
  return ids.map((id) => {
    const player = tables(lib).players.find((p) => p.id === id && !p.archivedAt && !p.deletedAt);
    validateRecord(!!player);
    return player.displayName;
  });
}

// The opening visit establishes the initial score. Subsequent visits have
// one contract each. Zero means free scoring and negative values mean rings.
const contracts = [0, 20, 19, -2, 18, 17, -3, 16, 15, 25];

export function practiceGame(mode: string, names: string[] | undefined, seed: number) {
  if (mode === 'clock' && names === undefined) return;
  if (!isGame(mode)) {
    validateRecord(names === undefined);
    return;
  }
  validateRecord(
    Array.isArray(names) &&
      names.length <= 8 &&
      ((mode !== 'killer' && mode !== 'clock') || names.length >= 2) &&
      names.every(
        (name) =>
          typeof name === 'string' && name.trim() && name.length <= 120 && !/\p{Cc}/u.test(name),
      ),
  );
  const players = (names.length ? names : ['']).map((name, i) => ({
    name,
    score: mode === 'killer' ? 3 : 0,
    number: mode === 'killer' ? clockwiseSectors[(seed + i * 7) % 20]! : 0,
    armed: false,
    winner: false,
  }));
  const rounds =
    mode === 'shanghai' ? 7 : mode === 'baseball' ? 9 : mode === 'halveIt' ? contracts.length : 0;
  let index = 0,
    round = 1,
    rings = 0,
    finished = false;
  function target() {
    const player = players[index]!;
    if (mode === 'clock') return player.score === 20 ? 25 : player.score + 1;
    if (mode === 'killer') return player.armed ? 0 : player.number;
    return mode === 'halveIt' ? contracts[round - 1]! : round;
  }

  function play(hit: BoardHit, last: boolean) {
    const player = players[index]!;
    const goal = target();
    const { sector, multiplier } = hit;
    if (mode === 'killer') {
      if (multiplier !== 2) return false;
      if (!player.armed) {
        if (sector !== player.number) return false;
        player.armed = true;
      } else {
        const victim = players.find((p) => p.number === sector && p.score > 0);
        if (!victim) return false;
        victim.score--;
        const alive = players.filter((p) => p.score);
        if (alive.length === 1) finished = alive[0]!.winner = true;
      }
      return true;
    }
    const scored = sector !== 0 && (goal === 0 || goal === sector || goal === -multiplier);
    if (scored) {
      rings |= 1 << (multiplier - 1);
      player.score += mode === 'clock' ? 1 : mode === 'baseball' ? multiplier : multiplier * sector;
      if ((mode === 'shanghai' && rings === 7) || (mode === 'clock' && player.score === 21)) {
        finished = player.winner = true;
      }
    }
    if (last && rounds) {
      if (mode === 'halveIt' && rings === 0) player.score = Math.floor(player.score / 2);
      if (!finished && round === rounds && index === players.length - 1) {
        const top = Math.max(...players.map((p) => p.score));
        players.forEach((p) => {
          p.winner = p.score === top;
        });
        finished = true;
      }
    }
    return scored;
  }

  function advance() {
    rings = 0;
    do {
      index = (index + 1) % players.length;
      if (!index) round++;
    } while (mode === 'killer' && !players[index]!.score);
  }
  function view() {
    return { players: players.map((p) => ({ ...p })), index, round, rounds, goal: target() };
  }
  return {
    play,
    advance,
    view,
    target,
    get eliminated() {
      return mode === 'killer' && !players[index]!.score;
    },
    get finished() {
      return finished;
    },
    get score() {
      return players[index]!.score;
    },
  };
}
