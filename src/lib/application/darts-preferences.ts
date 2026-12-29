import { isRecord } from './local-preferences';

export const feedbackKey = 'scoretrackrr.darts-feedback';
export const defaultFeedback = {
  color: 'green',
  sound: 'arcade',
  celebrations: true,
  changeSound: true,
} as const;

export type FeedbackSettings = {
  color: 'green' | 'yellow' | 'violet';
  sound: 'arcade' | 'classic';
  celebrations: boolean;
  changeSound: boolean;
};

function valid(value: unknown): value is FeedbackSettings {
  return (
    isRecord(value) &&
    (value.color === 'green' || value.color === 'yellow' || value.color === 'violet') &&
    (value.sound === 'arcade' || value.sound === 'classic') &&
    typeof value.celebrations === 'boolean' &&
    typeof value.changeSound === 'boolean'
  );
}

let settings: FeedbackSettings = defaultFeedback;
export function feedbackSettings() {
  return settings;
}
export function restoreFeedback(value: unknown) {
  settings = defaultFeedback;
  if (typeof value !== 'string' || value.length > 100000) return;
  try {
    const saved: unknown = JSON.parse(value);
    if (valid(saved)) settings = saved;
  } catch {
    // A malformed optional color preference must not block scoring.
  }
}
