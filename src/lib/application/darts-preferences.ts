import { isRecord, readPreference, writePreference } from './local-preferences';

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

let fallback: FeedbackSettings | undefined;
export function feedbackSettings(): FeedbackSettings {
  return fallback ?? readPreference(feedbackKey, valid) ?? defaultFeedback;
}

export function saveFeedback(settings: FeedbackSettings) {
  fallback = writePreference(feedbackKey, settings) ? undefined : { ...settings };
}
