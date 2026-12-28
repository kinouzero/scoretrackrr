import type { BoardHit } from './granboard/protocol';
import { awardDuration } from './granboard/feedback';
import { readPreference, writePreference } from './local-preferences';

import type { DartsAward, DartsOutcome } from '#lib/domain/games/darts-feedback';
import { feedbackSettings } from './darts-preferences';
export type { DartsOutcome };
type SoundEvent = DartsOutcome | DartsAward | 'change';

const preferenceKey = 'scoretrackrr.darts-sound';
let soundEnabled = true;
let useStorage = true;
let audio: AudioContext | undefined;

export function dartsSoundEnabled() {
  return useStorage
    ? (readPreference(preferenceKey, (value): value is boolean => typeof value === 'boolean') ??
        soundEnabled)
    : soundEnabled;
}

export function setDartsSoundEnabled(enabled: boolean) {
  if (!enabled) stopDartsSound();
  soundEnabled = enabled;
  useStorage = writePreference(preferenceKey, enabled);
}

export async function unlockDartsAudio() {
  if (!dartsSoundEnabled()) return;
  const session = (navigator as Navigator & { audioSession?: { type: string } }).audioSession;
  if (session) {
    try {
      session.type = 'playback';
    } catch {
      // The browser can still play sound using its default audio session.
    }
  }
  try {
    audio ??= new AudioContext();
    if (audio.state !== 'running') await audio.resume();
  } catch {
    // Scoring remains available on devices without audio.
  }
}

type Pulse = readonly [from: number, to: number, seconds: number];
type Cue = { wave: OscillatorType | 'brass'; volume: number; pulses: readonly Pulse[] };

const brassHarmonics = new Float32Array([0, 1, 0.87, 0.63, 0.39, 0.24, 0.13, 0.07]);
const brassPhase = new Float32Array(brassHarmonics.length);
let brassWave: PeriodicWave | undefined;

const strike: Pulse = [760, 185, 0.105];
const impact = (count: number): Cue => ({
  wave: 'sawtooth',
  volume: 0.16,
  pulses: Array<Pulse>(count).fill(strike),
});
const hits = [impact(1), impact(2), impact(3)];
const outerBull: Cue = { wave: 'triangle', volume: 0.24, pulses: [[245, 890, 0.22]] };
const innerBull: Cue = {
  wave: 'triangle',
  volume: 0.24,
  pulses: [
    [290, 1230, 0.12],
    [1230, 500, 0.19],
  ],
};
const miss: Cue = { wave: 'sine', volume: 0.24, pulses: [[350, 110, 0.09]] };
const bust: Cue = {
  wave: 'sawtooth',
  volume: 0.26,
  pulses: [
    [330, 262, 0.16],
    [262, 196, 0.19],
    [196, 98, 0.36],
  ],
};
const legWin: Cue = {
  wave: 'brass',
  volume: 0.25,
  pulses: [
    [523, 523, 0.11],
    [659, 659, 0.11],
    [784, 784, 0.22],
  ],
};
const matchWin: Cue = {
  wave: 'brass',
  volume: 0.27,
  pulses: [
    [392, 392, 0.1],
    [523, 523, 0.11],
    [659, 659, 0.11],
    [784, 784, 0.12],
    [1047, 1047, 0.28],
  ],
};

const signals: Record<'close' | 'change' | 'inactive', Cue> = {
  close: {
    wave: 'triangle',
    volume: 0.23,
    pulses: [
      [450, 970, 0.09],
      [980, 1750, 0.21],
    ],
  },
  change: {
    wave: 'sine',
    volume: 0.23,
    pulses: [
      [590, 420, 0.08],
      [420, 840, 0.15],
    ],
  },
  inactive: { wave: 'triangle', volume: 0.15, pulses: [[205, 86, 0.12]] },
};

// Original arcade sweeps. Each pair follows an outward and return LED pass.
function celebration(award: DartsAward): Cue {
  const ranges = {
    lowTon: [160, 860],
    highTon: [210, 1280],
    ton80: [370, 1980],
    hatTrick: [115, 1560],
    threeInABed: [245, 1140],
    threeInTheBlack: [86, 1860],
    whiteHorse: [320, 1420],
  } as const satisfies Record<DartsAward, readonly [number, number]>;
  const [base, peak] = ranges[award];
  // Four passes, with a shorter audio tail on the final return.
  const sweep = awardDuration(award) / 1000 / 4;
  return {
    wave: 'triangle',
    volume: 0.2,
    pulses: [
      [peak, base, 0.15],
      [base, peak, sweep - 0.19],
      [peak, base * 1.25, sweep - 0.02],
      [base, peak * 1.15, sweep - 0.02],
      [peak * 1.15, base, 0.62],
    ],
  };
}

function cueFor(hit: BoardHit | undefined, outcome: SoundEvent): Cue {
  if (outcome === 'win') return matchWin;
  if (outcome === 'legWin') return legWin;
  if (outcome === 'bust') return bust;
  if (outcome === 'close' || outcome === 'change' || outcome === 'inactive')
    return signals[outcome];
  if (outcome !== 'hit') return celebration(outcome);
  if (!hit) return hits[0]!;
  if (hit.sector === 0) return miss;
  if (hit.sector === 25) return hit.multiplier === 2 ? innerBull : outerBull;
  return hits[hit.multiplier - 1] ?? hits[0]!;
}

let playing: OscillatorNode | undefined;
let arcadeWave: PeriodicWave | undefined;

export function stopDartsSound() {
  const previous = playing;
  playing = undefined;
  previous?.stop();
}

export function playDartsSound(hit: BoardHit | undefined, outcome: SoundEvent, thenChange = false) {
  stopDartsSound();
  if (!dartsSoundEnabled() || audio?.state !== 'running') return;
  const settings = feedbackSettings();
  if (outcome === 'change' && !settings.changeSound) return;
  try {
    playCue(audio, cueFor(hit, outcome), settings.sound === 'arcade', thenChange);
  } catch {
    // A suspended or unavailable audio device must never interrupt a scored visit.
  }
}

function playCue(audio: AudioContext, cue: Cue, arcade: boolean, thenChange: boolean) {
  const { wave, volume, pulses } = cue;
  const oscillator = audio.createOscillator();
  const envelope = audio.createGain();
  const start = audio.currentTime;
  let time = start;
  const brass = wave === 'brass';
  if (brass) {
    brassWave ??= audio.createPeriodicWave(brassPhase, brassHarmonics);
    oscillator.setPeriodicWave(brassWave);
  } else if (arcade && wave !== 'sine') {
    // Bright attack with an uneven metallic overtone, softer on bull sweeps.
    const harmonics = new Float32Array([0, 1, 0.36, 0.14, 0.08, 0.21, 0.05, 0.12, 0, 0.04]);
    arcadeWave ??= audio.createPeriodicWave(new Float32Array(harmonics.length), harmonics);
    oscillator.setPeriodicWave(arcadeWave);
  } else {
    oscillator.type = wave;
  }
  for (const [from, to, duration] of pulses) {
    const end = time + duration;
    oscillator.frequency.setValueAtTime(from, time);
    oscillator.frequency.exponentialRampToValueAtTime(to, end);
    envelope.gain.setValueAtTime(0.001, time);
    envelope.gain.exponentialRampToValueAtTime(
      volume,
      time + (brass ? 0.026 : arcade ? 0.005 : 0.015),
    );
    if (arcade && !brass) {
      envelope.gain.exponentialRampToValueAtTime(volume * 0.52, time + duration * 0.47);
      if (duration > 0.5)
        envelope.gain.exponentialRampToValueAtTime(volume * 0.73, time + duration * 0.8);
    }
    if (brass) envelope.gain.exponentialRampToValueAtTime(volume * 0.8, time + duration * 0.68);
    envelope.gain.exponentialRampToValueAtTime(0.001, end);
    time = end + 0.018;
  }
  oscillator.connect(envelope).connect(audio.destination);
  oscillator.start(start);
  oscillator.stop(time);
  playing = oscillator;
  oscillator.onended = () => {
    if (playing !== oscillator) return;
    playing = undefined;
    if (thenChange) playDartsSound(undefined, 'change');
  };
}
