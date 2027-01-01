import { decodeHit, type BoardHit } from '#lib/application/granboard/protocol';
import { feedbackKey, restoreFeedback } from '#lib/application/darts-preferences';
import {
  audienceCue,
  challengeLight,
  checkoutLight,
  cricketLight,
  impactCue,
  impactLights,
  type LightOutcome,
  readyLight,
} from '#lib/application/granboard/feedback';
import { clockwiseSectors as clockwise, dartScore } from '#lib/domain/games/dartboard';
import { dartsFeedback, type VisitProgress } from '#lib/domain/games/darts-feedback';
import type { ScoreCommand } from '#lib/domain/engine/types';
import { x01CheckoutPage } from '#lib/domain/games/checkouts';
import { createX01Game, x01Version, type X01State } from '#lib/domain/games/darts';
import {
  createCricketGame,
  cricketTargets,
  cricketVersion,
  type CricketState,
} from '#lib/domain/games/cricket';
import { validateRecord } from '#lib/storage/errors';
import { tables, type Library } from './library';
import type { Lang, Values } from './types';
import { practiceAudience } from './audience';
import { countHit, emptyBoard, trainingProfiles, type GhostLeg } from './dart-reports';

import { games, gameRoster, practiceGame } from './darts-games';
import { chart, historyRows, nextLevel } from './darts-history';

const modes = [
  ...games,
  'clock',
  'doubles',
  'bobs27',
  'triples',
  'checkout',
  'sprint',
  'x01',
  'cricket',
  'ghost',
  'coach',
  'lights',
] as const;
const cap = 300;
type Mode = (typeof modes)[number];
type Memory = {
  mode: Mode;
  start: number;
  doubleOut: boolean;
  level: number;
  seed: number;
  players?: string[];
  targets?: number[];
  progressive?: boolean;
  started?: number;
  deadline?: number;
  waiting: boolean;
  lastButton?: number;
  throws: number[];
  ghost?: Pick<GhostLeg, 'cricket' | 'name' | 'points' | 'visits'>;
  lesson?: { name: string; targets: number[] };
};
const one = (sector: number, multiplier = 1) => ({ sector, multiplier });
const unpack = (code: number) => one(Math.floor(code / 10), code % 10);
const notation = ({ sector, multiplier }: BoardHit) =>
  sector === 0
    ? '–'
    : (multiplier === 3 ? 'T' : multiplier === 2 ? 'D' : '') + (sector === 25 ? 'Bull' : sector);
const finish = (score: number, used: number, doubles: boolean) =>
  x01CheckoutPage(score, 3 - used, doubles, 0, 1).routes[0] ?? [];

function begin(lib: Library, values: Values, now: number): Memory {
  const mode = values.mode as Mode;
  const timed = mode === 'sprint' || mode === 'lights';
  const seconds = Number(values.seconds ?? (timed ? '60' : '0'));
  validateRecord([0, 30, 60, 120, 180].includes(seconds) && (!timed || seconds > 0));
  const players = gameRoster(lib, mode, values.players);
  const progressive = (mode === 'x01' || mode === 'cricket') && values.level === 'progressive';
  const memory: Memory = {
    started: now,
    players,
    progressive,
    mode,
    start: mode === 'bobs27' ? 27 : Number(values.start ?? (mode === 'checkout' ? '40' : '301')),
    doubleOut: mode === 'checkout' || values.doubleOut === 'true',
    level: progressive ? nextLevel(historyRows(values.history)) : Number(values.level ?? '2'),
    seed: Math.floor(Math.random() * 1_000_000),
    deadline: seconds ? now + seconds * 1000 : undefined,
    waiting: false,
    throws: [],
  };
  if (mode === 'targets') {
    validateRecord(
      typeof values.targets === 'string' && /^\d{2,3}(,\d{2,3}){0,11}$/.test(values.targets),
    );
    memory.targets = values.targets.split(',').map(Number);
  }
  if (mode === 'ghost') {
    const source = trainingProfiles(lib).ghosts.find((leg) => leg.id === values.ghost);
    validateRecord(source !== undefined && !seconds);
    const { name, cricket, points, visits } = source;
    memory.ghost = { name, cricket, points, visits };
    memory.start = source.start;
    memory.doubleOut = source.doubleOut;
  }
  if (mode === 'coach') {
    const plan = trainingProfiles(lib).coaches.find((row) => row.id === values.coach);
    validateRecord(plan !== undefined);
    memory.lesson = {
      name: plan.name,
      targets: plan.targets.map((t) => t.sector * 10 + t.multiplier),
    };
  }
  return memory;
}

function validGhost(ghost: Memory['ghost'], start: number) {
  if (
    !ghost ||
    typeof ghost.name !== 'string' ||
    typeof ghost.cricket !== 'boolean' ||
    typeof ghost.points !== 'boolean' ||
    !Array.isArray(ghost.visits) ||
    !ghost.visits.length ||
    ghost.visits.length > 100
  )
    return false;
  let total = 0;
  for (const [i, visit] of ghost.visits.entries()) {
    if (
      !Array.isArray(visit) ||
      !visit.length ||
      visit.length > 3 ||
      !visit.every(Number.isSafeInteger)
    )
      return false;
    if (ghost.cricket) {
      if (i !== ghost.visits.length - 1 && visit.length !== 3) return false;
      for (const code of visit) {
        const hit = unpack(code);
        dartScore(hit.sector, hit.multiplier);
      }
    } else {
      if (visit.length !== 1 || visit[0]! < 0 || visit[0]! > 180 || total >= start) return false;
      total += visit[0]!;
    }
  }
  return ghost.cricket || total === start;
}

function validStart({ mode, start, doubleOut, ghost }: Memory) {
  if (mode === 'bobs27') return start === 27;
  if (mode === 'checkout')
    return start >= 2 && start <= 170 && doubleOut && finish(start, 0, true).length > 0;
  return ghost ? start >= 101 && start <= 701 : [101, 201, 301, 401, 501, 601, 701].includes(start);
}

function validate(saved: Memory) {
  validateRecord(
    !!saved &&
      modes.includes(saved.mode) &&
      Number.isInteger(saved.start) &&
      typeof saved.doubleOut === 'boolean' &&
      [1, 2, 3].includes(saved.level) &&
      (saved.progressive === undefined ||
        saved.progressive === false ||
        (saved.progressive === true && (saved.mode === 'x01' || saved.mode === 'cricket'))) &&
      (saved.started === undefined ||
        (Number.isSafeInteger(saved.started) && saved.started >= 0 && saved.started <= 8.64e15)) &&
      (saved.players === undefined || !saved.deadline) &&
      Number.isSafeInteger(saved.seed) &&
      saved.seed >= 0 &&
      saved.seed < 1_000_000 &&
      (saved.deadline === undefined ||
        (Number.isSafeInteger(saved.deadline) &&
          saved.deadline > 0 &&
          saved.deadline <= 8.64e15)) &&
      (saved.lastButton === undefined || Number.isSafeInteger(saved.lastButton)) &&
      (!['sprint', 'lights'].includes(saved.mode) || saved.deadline !== undefined) &&
      (saved.mode === 'ghost'
        ? !saved.deadline && validGhost(saved.ghost, saved.start)
        : saved.ghost === undefined) &&
      (saved.mode === 'coach'
        ? typeof saved.lesson?.name === 'string' &&
          Array.isArray(saved.lesson.targets) &&
          saved.lesson.targets.length > 0 &&
          saved.lesson.targets.length <= 6 &&
          saved.lesson.targets.every((code) => {
            const { sector, multiplier } = unpack(code);
            return (
              Number.isSafeInteger(code) &&
              (sector === 25 || (sector > 0 && sector <= 20)) &&
              [1, 2].includes(multiplier)
            );
          })
        : saved.lesson === undefined) &&
      validStart(saved) &&
      typeof saved.waiting === 'boolean' &&
      Array.isArray(saved.throws) &&
      saved.throws.length <= cap &&
      saved.throws.every(Number.isSafeInteger),
  );
}

function aim(leg: X01State | CricketState, doubleOut: boolean) {
  if ('marks' in leg) {
    // When behind, score on the most valuable open sector first.
    const cpu = leg.marks.cpu!,
      player = leg.marks.player!;
    const extra =
      leg.totals.cpu! < leg.totals.player!
        ? cpu.findIndex((n, i) => n === 3 && player[i]! < 3)
        : -1;
    // A live leg must have an open bed or a scoring opportunity for the trailing CPU.
    const target = cricketTargets[extra >= 0 ? extra : cpu.findIndex((n) => n < 3)];
    validateRecord(target !== undefined);
    return one(target, target === 25 ? 2 : 3);
  }
  const score = leg.totals.cpu!;
  const route = finish(score, leg.dartsUsed, doubleOut)[0];
  if (route) return route;
  if (score > 60) return one(20, 3);
  // Every positive even score up to 40 already has a route. Leave a double for next time.
  return one(score > 40 ? score - 40 : 1);
}
function opponent(target: BoardHit, level: number, random: () => number) {
  const success = [0.13, 0.34, 0.69][level - 1]!;
  if (random() < success) return target;
  if (random() < [0.18, 0.08, 0.025][level - 1]!) return one(0);
  if (target.sector === 25) return random() < 0.45 ? one(25) : one(1 + Math.floor(random() * 20));
  if (random() < 0.48) return one(target.sector);
  const i = clockwise.indexOf(target.sector);
  return one(
    clockwise[(i + (random() < 0.5 ? 19 : 1)) % 20]!,
    random() < 0.12 ? target.multiplier : 1,
  );
}

// Replaying the same throws after undo or a relaunch must give the same bot reply.
function practice(saved: Memory) {
  const { mode, start, doubleOut, level, ghost, lesson } = saved;
  const table = practiceGame(mode, saved.players, saved.seed, saved.targets);
  const game = ghost ? (ghost.cricket ? 'cricket' : 'x01') : mode;
  const cricketPoints = ghost?.points ?? true;
  const engine =
    game === 'x01'
      ? createX01Game(x01Version(start, doubleOut, '').definition)
      : game === 'cricket'
        ? createCricketGame(cricketVersion(cricketPoints, '').definition)
        : undefined;
  const config = { mode: 'individual' as const, ownerIds: ['player', 'cpu'] };
  let leg = engine?.initialState(config) as X01State | CricketState | undefined;
  let seed = saved.seed;
  const random = () => {
    seed = (seed * 16807 + 1) % 2147483647;
    return seed / 2147483647;
  };
  let effect: LightOutcome = 'hit';
  let progress: VisitProgress = { darts: [], visitMarks: 0 };
  const bobs27 = mode === 'bobs27';
  const doubles = mode === 'doubles' || bobs27;
  let darts = 0,
    used = 0,
    hits = 0,
    bust = false,
    score = mode === 'checkout' || bobs27 ? start : 0;
  let status = 'active';
  const distribution = emptyBoard();
  const goal = table
    ? 0
    : lesson
      ? lesson.targets.length * 2
      : mode === 'triples'
        ? 20
        : mode === 'clock' || doubles
          ? 21
          : 0;
  let visits = 0;
  let scoredThisVisit = false;
  let lit = mode === 'lights' ? 1 + Math.floor(random() * 20) : 0;
  let recent: string[] = [],
    reply: string[] = [];
  function target() {
    if (lesson) return unpack(lesson.targets[hits % lesson.targets.length]!);
    if (lit) return one(lit, hits < 3 ? 1 : hits < 6 ? 2 : 3);
    const position = bobs27 ? visits : hits;
    return one(position === 20 ? 25 : position + 1, mode === 'triples' ? 3 : doubles ? 2 : 1);
  }
  function send(ownerId: string, hit: BoardHit | number) {
    validateRecord(engine !== undefined && leg !== undefined);
    const action: ScoreCommand = {
      type: 'record' as const,
      ownerId,
      values:
        typeof hit === 'number'
          ? { total: hit, checkout: Number(doubleOut && hit === leg.totals[ownerId]) }
          : { sector: hit.sector, multiplier: hit.multiplier },
    };
    for (const event of engine.decide(leg, action, config)) {
      leg = engine.evolve(leg, event, config) as X01State | CricketState;
    }
    if (leg.status === 'finished') status = ownerId === 'player' ? 'won' : 'lost';
  }
  function replay(recording: NonNullable<Memory['ghost']>) {
    for (const code of recording.visits[visits++]!) {
      if (status !== 'active') break;
      const recorded = recording.cricket ? unpack(code) : code;
      reply.push(typeof recorded === 'number' ? String(recorded) : notation(recorded));
      send('cpu', recorded);
    }
    // Cricket can score differently against new opponents. Never invent extra
    // darts after the recording if the score leaves neither side eligible.
    if (visits === recording.visits.length && status === 'active') status = 'draw';
  }
  function change() {
    saved.waiting = false;
    if (table && !table.finished) table.advance();
    if (leg && leg.turn === 1 && status === 'active') {
      reply = [];
      if (ghost) return replay(ghost);
      for (let i = 0; i < 3 && leg.turn === 1 && status === 'active'; i++) {
        const dart = opponent(aim(leg, doubleOut), level, random);
        reply.push(notation(dart));
        send('cpu', dart);
      }
    }
  }
  function play(hit: BoardHit, hold: boolean) {
    validateRecord(status === 'active' && !saved.waiting && darts < cap);
    const points = dartScore(hit.sector, hit.multiplier);
    darts++;
    countHit(distribution, hit.sector, hit.multiplier);
    if (!used) recent = [];
    recent.push(notation(hit));
    used = (used + 1) % 3;
    bust = false;
    if (leg) {
      const before = leg;
      send('player', hit);
      if (!before.dartsUsed) progress = { darts: [], visitMarks: 0 };
      const feedback = dartsFeedback(
        before,
        leg,
        'player',
        progress,
        hit,
        leg.status === 'finished',
        cricketPoints,
      );
      progress = feedback;
      effect = feedback.award ?? feedback.outcome;
      bust = 'bust' in leg && leg.bust;
      used = leg.dartsUsed;
    } else if (table) {
      const scored = table.play(hit, !used);
      effect = scored ? 'hit' : 'inactive';
      if (scored) hits++;
      if (table.finished) status = 'won';
      if (table.eliminated) used = 0;
    } else if (mode === 'sprint') {
      score += points;
    } else if (bobs27) {
      const { sector } = target();
      effect = hit.sector === sector && hit.multiplier === 2 ? 'hit' : 'inactive';
      if (effect === 'hit') {
        score += points;
        hits++;
        scoredThisVisit = true;
      }
      if (!used) {
        // The entire visit belongs to one double. Only a three-dart miss costs points.
        if (!scoredThisVisit) score -= 2 * sector;
        scoredThisVisit = false;
        visits++;
        bust = score < 0;
        if (bust) status = 'lost';
        else if (visits === goal) status = 'won';
      }
    } else if (mode === 'lights') {
      const required = target().multiplier;
      effect =
        hit.sector === lit && (required === 1 || hit.multiplier === required) ? 'hit' : 'inactive';
      if (effect === 'hit') score = ++hits;
      // Pick uniformly from the other nineteen sectors, never the current one.
      lit = 1 + ((lit + Math.floor(random() * 19)) % 20);
    } else if (mode === 'checkout') {
      score -= points;
      bust = score < 2 && !(score === 0 && hit.multiplier === 2);
      if (!bust && score === 0) status = 'won';
      else if (bust || !used) {
        used = 0;
        score = start;
      }
    } else if (
      hit.sector === target().sector &&
      (mode === 'clock' ||
        (lesson && target().multiplier === 1) ||
        hit.multiplier === target().multiplier)
    ) {
      hits++;
      if (hits === goal) status = 'won';
    }
    if (!used && status === 'active') {
      if (hold) saved.waiting = true;
      else change();
    }
  }
  // A premature button press fills the rest of the visit, reversible with one undo.
  function skip() {
    const missing = Math.min(3 - used, cap - darts);
    validateRecord(missing > 0);
    for (let i = 0; i < missing; i++) play(one(0), true);
    change();
  }
  const waiting = saved.waiting;
  saved.waiting = false;
  saved.throws.forEach((code, i) => {
    if (code === 0) skip();
    else play(unpack(code), waiting && i === saved.throws.length - 1);
  });
  validateRecord(saved.waiting === waiting);
  function input(hit: BoardHit, hold: boolean) {
    play(hit, hold);
    saved.throws.push(hit.sector * 10 + hit.multiplier);
  }
  function outcome(now: number) {
    if (status !== 'active') return status;
    // The limit counts human darts. The final physical visit still needs its
    // button press and opponent reply, exactly as with manual scoring.
    if (darts >= cap && !(saved.waiting && leg?.turn === 1)) return 'limit';
    return saved.deadline !== undefined && now >= saved.deadline ? 'expired' : 'active';
  }
  function view(now: number, restoreLights: boolean) {
    const total = table?.score ?? leg?.totals.player ?? score;
    const result = outcome(now);
    const route =
      result === 'active' && !saved.waiting && (mode === 'checkout' || game === 'x01')
        ? finish(total, used, doubleOut)
        : [];
    const aiming = result === 'active' && !saved.waiting;
    const goalSector = table?.target() ?? 0;
    const required = !aiming
      ? undefined
      : goalSector > 0
        ? one(goalSector, table!.factor())
        : goal || lit
          ? target()
          : undefined;
    const goalNotation = required ? notation(required) : '';
    const grid = leg && 'marks' in leg ? leg.marks : undefined;
    const next = required ?? route[0];
    const lights =
      result !== 'active' || saved.waiting
        ? undefined
        : next
          ? lit || mode === 'targets'
            ? challengeLight(next)
            : checkoutLight(next.sector)
          : grid
            ? cricketLight(grid, 'player', cricketPoints)
            : used === 0 || restoreLights
              ? readyLight()
              : undefined;
    return {
      lights,
      effect,
      session: {
        mode,
        table: table?.view(),
        progressive: saved.progressive ?? false,
        game,
        cricketPoints,
        source: ghost?.name ?? lesson?.name,
        visits,
        visitCount: bobs27 ? goal : (ghost?.visits.length ?? 0),
        start,
        doubleOut,
        level,
        status: result,
        target: goalNotation,
        darts,
        hits,
        score: total,
        opponent: leg?.totals.cpu ?? 0,
        used,
        goal,
        waiting: saved.waiting,
        bust,
        deadline: saved.deadline,
        recent: [...recent],
        reply: [...reply],
        checkout: route.map(notation),
        marks: grid?.player ?? [],
        opponentMarks: grid?.cpu ?? [],
        distribution: distribution.map((bed) => [...bed]),
      },
    };
  }
  function advance() {
    if (saved.waiting) change();
    else {
      skip();
      saved.throws.push(0);
    }
  }
  return { input, outcome, view, advance };
}

// Keep just the last accepted practice state for this library. A new session,
// undo, different save, or relaunch always reconstructs the game from its darts.
const lastPractice = new WeakMap<
  Library,
  {
    data: string;
    saved: Memory;
    round: ReturnType<typeof practice>;
  }
>();

function openPractice(
  lib: Library,
  action: string,
  values: Values,
  data: string | undefined,
  now: number,
) {
  const cached = lastPractice.get(lib);
  // An invalid command must never leave a partially changed round available.
  lastPractice.delete(lib);
  if (action !== 'start' && action !== 'undo' && cached && cached.data === data) return cached;
  if (action !== 'start')
    validateRecord(typeof data === 'string' && data.length > 0 && data.length <= 6000);
  const saved: Memory = action === 'start' ? begin(lib, values, now) : JSON.parse(data!);
  validate(saved);
  if (action === 'undo' && (saved.deadline === undefined || now < saved.deadline)) {
    validateRecord(saved.throws.length > 0);
    saved.throws.pop();
    saved.waiting = false;
  }
  return { saved, round: practice(saved) };
}

export type PracticeSession = ReturnType<ReturnType<typeof practice>['view']>['session'];

export function dartsLab(lib: Library, action: string, values: Values, lang: Lang, data?: string) {
  if (action === 'stats') return { reports: trainingProfiles(lib).reports };
  if (action === 'plans') {
    const { ghosts, coaches } = trainingProfiles(lib);
    return {
      ghosts: ghosts.map(({ visits, ...meta }) => ({ ...meta, count: visits.length })),
      coaches,
    };
  }
  if (action === 'history') {
    validateRecord(modes.includes(values.mode as Mode));
    const rows = historyRows(values.history);
    if (data) {
      const now = Date.now();
      const { saved, round } = openPractice(lib, 'resume', {}, data, now);
      validateRecord(saved.mode === values.mode);
      const { session } = round.view(now, false);
      // Undoing a terminal dart retracts its history point and any promotion.
      const id = String(saved.started ?? 0) + '-' + saved.seed;
      const index = rows.findIndex((row) => row.id === id);
      const previous = index < 0 ? undefined : rows.splice(index, 1)[0];
      if (session.status !== 'active' && session.darts) {
        const { status, darts, hits, score, level, progressive, table } = session;
        rows.push({
          id,
          // Older saves have no start time. Preserve their first archival date on relaunch.
          date: saved.started ?? previous?.date ?? now,
          status,
          darts,
          hits,
          score: table ? Math.max(...table.players.map((p) => p.score)) : score,
          level,
          progressive,
        });
        if (rows.length > 30) rows.shift();
      }
      // Both apps refresh history right after undo. Keep that replay for the corrected dart.
      lastPractice.set(lib, { data, saved, round });
    }
    return { history: chart(values.mode!, rows) };
  }
  // A queued Bluetooth callback can outlive the lab screen. The active match
  // has exclusive use of the board, but offline/manual practice may continue.
  if (action === 'board')
    validateRecord(!tables(lib).matches.some((match) => match.status === 'in_progress'));
  restoreFeedback(lib.preferences[feedbackKey]);
  const now = Date.now();
  const { saved, round } = openPractice(lib, action, values, data, now);
  let impact: BoardHit | undefined;
  let next = false;
  if (action === 'throw') {
    validateRecord(round.outcome(now) === 'active' && !saved.waiting);
    validateRecord(typeof values.sector === 'string' && /^\d{1,2}$/.test(values.sector));
    impact = one(Number(values.sector), Number(values.multiplier));
    round.input(impact, false);
  } else if (action === 'next') {
    validateRecord(round.outcome(now) === 'active' && saved.waiting);
    round.advance();
    next = true;
  } else if (action === 'board') {
    const frame = values.frame;
    validateRecord(typeof frame === 'string' && frame.length <= 256);
    for (const token of frame.match(/[^@\s]+@/g) ?? []) {
      if (round.outcome(now) !== 'active') break;
      if (token === 'BTN@') {
        if (
          saved.lastButton !== undefined &&
          now >= saved.lastButton &&
          now - saved.lastButton < 450
        )
          continue;
        saved.lastButton = now;
        impact = undefined;
        round.advance();
        next = true;
      } else if (!saved.waiting) {
        const hit = decodeHit(token);
        if (hit) {
          impact = hit;
          round.input(hit, true);
        }
      }
    }
  } else validateRecord(['start', 'resume', 'undo'].includes(action));
  const restoreLights = action === 'undo' || (action === 'board' && values.frame === 'READY');
  const { session, lights, effect } = round.view(now, restoreLights);
  const won = session.status === 'won';
  // The board button can complete the last visit by filling in missed darts.
  if (next && (won || (saved.mode === 'bobs27' && session.bust))) impact = one(0);
  const sound = impact
    ? won
      ? 'win'
      : session.bust
        ? 'bust'
        : effect === 'inactive' &&
            (session.table || saved.mode === 'lights' || saved.mode === 'bobs27')
          ? 'miss'
          : impactCue(impact)
    : next
      ? 'next'
      : undefined;
  const boardWrites = impact
    ? impactLights(impact, won ? 'win' : session.bust ? 'bust' : effect).map((light) =>
        Array.from(light),
      )
    : [];
  if (lights) boardWrites.push(Array.from(lights));
  const encoded = JSON.stringify(saved);
  validateRecord(encoded.length <= 6000);
  lastPractice.set(lib, { data: encoded, saved, round });
  const audienceSound = impact && sound ? audienceCue(sound, effect) : undefined;
  return {
    session: { ...session, audience: practiceAudience(session, lang) },
    data: encoded,
    boardWrites,
    sound,
    audienceSound,
  };
}
