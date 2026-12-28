import { participantName } from '#lib/domain/participants';
import type { MatchRecord } from '#lib/domain/records';
import type { ScoreCommand } from '#lib/domain/engine/types';
import { messages } from '#lib/i18n/index';
export function yamsScoreLabel(
  match: MatchRecord,
  command: Extract<ScoreCommand, { type: 'record' }>,
) {
  return messages.yams.entry(
    participantName(match, command.ownerId),
    messages.yams.categories[command.values.category!]!,
    command.values.points!,
  );
}
