import type { DartsAward, DartsOutcome } from '#lib/domain/games/darts-feedback';
import { clockwiseSectors as clockwise } from '#lib/domain/games/dartboard';
import { feedbackSettings } from '../darts-preferences';
import { cricketTargetStatus, cricketTargets, type CricketState } from '#lib/domain/games/cricket';
import type { BoardHit } from './protocol';

const off = 0;
const red = 1;
const yellow = 3;
const green = 4;
const violet = 6;
const colorWheel = [red, 2, yellow, green, 5, violet] as const;
export type LightPattern = Uint8Array<ArrayBuffer>;
export type LightOutcome = DartsOutcome | DartsAward;
export const frameInterval = 145;
export function awardDuration(award: DartsAward) {
  return (award === 'lowTon' ? 32 : 38) * frameInterval;
}

function palette() {
  const color = feedbackSettings().color;
  return { primary: { green, violet, yellow }[color], guide: color === 'yellow' ? green : yellow };
}

function ring(color: number): LightPattern {
  return new Uint8Array(20).fill(color);
}

function spot(sector: number, color: number): LightPattern {
  const frame = ring(off);
  frame[sector - 1] = color;
  return frame;
}

function multiplierLights(
  { sector, multiplier }: BoardHit,
  primary: number,
  guide: number,
): LightPattern[] {
  const index = clockwise.indexOf(sector);
  const left = clockwise.at(index - 1)!;
  const right = clockwise[(index + 1) % clockwise.length]!;
  function spread(before: number, center: number, after: number) {
    const frame = spot(sector, center);
    frame[left - 1] = before;
    frame[right - 1] = after;
    return frame;
  }
  if (multiplier === 3) {
    // Three symmetric pulses, keeping the hit visible even between beats.
    return [
      spread(primary, primary, primary),
      spot(sector, guide),
      spread(guide, primary, guide),
      spot(sector, guide),
      spread(red, primary, red),
      spot(sector, primary),
    ];
  }
  return [spread(primary, guide, red), spread(guide, red, primary), spread(red, primary, guide)];
}

function doubleBull(): LightPattern {
  // The native bull fade accepts RGB, including blue beyond the static palette.
  const rgb = { green: [0, 220, 0], yellow: [225, 185, 0], violet: [160, 0, 220] }[
    feedbackSettings().color
  ];
  return Uint8Array.of(0x1f, ...rgb, 0, 60, 255, ...rgb, 2, 0, 20, 2, 0, 1);
}

export const readyLight = () => ring(palette().primary);
// The color signals the required ring even when the phone is out of sight.
export function challengeLight({ sector, multiplier }: BoardHit) {
  const color = multiplier === 3 ? violet : multiplier === 2 ? green : yellow;
  return sector === 25 ? ring(color) : spot(sector, color);
}

export function checkoutLight(sector: number) {
  const { guide } = palette();
  return sector === 25 ? ring(guide) : spot(sector, guide);
}

export function cricketLight(marks: CricketState['marks'], ownerId: string, points: boolean) {
  const frame = ring(off);
  const { primary, guide } = palette();
  let bull = off;
  cricketTargets.forEach((sector, index) => {
    const status = cricketTargetStatus(marks, ownerId, index, points);
    const color = status === 'close' ? primary : status === 'score' ? guide : off;
    if (sector === 25) bull = color;
    else frame[sector - 1] = color;
  });
  if (bull !== off && !frame.some(Boolean)) return ring(bull);
  return frame;
}

// Sweep two mirrored arcs between 3 and 20, reversing at each half-cycle.
function awardLights(award: DartsAward): LightPattern[] {
  const { primary, guide } = palette();
  const colors = {
    lowTon: [primary, 5],
    highTon: [red, 2, yellow],
    ton80: [yellow, 2, red, violet, 5, green],
    hatTrick: colorWheel,
    threeInABed: [guide, primary, violet],
    threeInTheBlack: [violet, 5, primary, guide],
    whiteHorse: [5, primary, guide],
  }[award];
  const count = awardDuration(award) / frameInterval;
  const frames = Array.from({ length: count }, (_, i) => {
    const phase = (i * 4) / count;
    const pass = Math.floor(phase);
    const head = Math.floor((phase - pass) * 16);
    const frame = ring(off);
    clockwise.forEach((sector, index) => {
      const distance = Math.abs(index - 10);
      const age = head - (pass % 2 ? 10 - distance : distance);
      if (age >= 0 && age < 7)
        frame[sector - 1] = colors[(pass + Math.floor((age * colors.length) / 7)) % colors.length]!;
    });
    return frame;
  });
  return [...frames, ring(off)];
}

export function impactCue(hit: BoardHit) {
  if (hit.sector === 0) return 'miss';
  if (hit.sector === 25) return hit.multiplier === 2 ? 'doubleBull' : 'bull';
  return hit.multiplier === 3 ? 'triple' : hit.multiplier === 2 ? 'double' : 'single';
}

// A visit earns one audience reaction. Keep the original cue for other sound styles.
export function audienceCue(cue: string, effect?: LightOutcome) {
  if (cue === 'miss' || cue === 'bust' || cue === 'win') return cue;
  switch (effect) {
    case 'ton80':
    case 'whiteHorse':
      return 'maximum';
    case 'lowTon':
    case 'highTon':
    case 'threeInABed':
    case 'hatTrick':
    case 'threeInTheBlack':
      return 'high';
    default:
      return cue;
  }
}

export function impactLights(hit: BoardHit, outcome: LightOutcome): LightPattern[] {
  if (outcome === 'win' || outcome === 'legWin') {
    return [
      ...colorWheel.map((_, step) => {
        const frame = ring(off);
        clockwise.forEach((number, index) => {
          frame[number - 1] = colorWheel[(index + step) % colorWheel.length]!;
        });
        return frame;
      }),
      ring(off),
    ];
  }
  if (outcome === 'bust') return [ring(violet)];
  if (outcome !== 'hit' && outcome !== 'inactive' && outcome !== 'close')
    return awardLights(outcome);
  if (hit.sector === 0) return [ring(red)];
  if (outcome === 'inactive') return [hit.sector === 25 ? ring(red) : spot(hit.sector, red)];
  const { primary, guide } = palette();
  if (outcome === 'close' && hit.multiplier !== 3) {
    const mark = (color: number) => (hit.sector === 25 ? ring(color) : spot(hit.sector, color));
    return [mark(primary), mark(guide), mark(primary)];
  }
  if (hit.sector === 25) {
    if (hit.multiplier === 2) return [doubleBull()];
    return [
      ring(primary),
      ...[0, 1, 2].map((step) => {
        const frame = ring(primary);
        clockwise.forEach((sector, index) => {
          if (index % 5 === step) frame[sector - 1] = guide;
        });
        return frame;
      }),
      ring(primary),
      ring(off),
    ];
  }
  return hit.multiplier > 1 ? multiplierLights(hit, primary, guide) : [spot(hit.sector, primary)];
}
