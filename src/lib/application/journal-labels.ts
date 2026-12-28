import type { AuditEntry } from '#lib/domain/journal';
import type { MatchRecord } from '#lib/domain/records';
import { participantName } from '#lib/domain/participants';
import { flip7Score } from '#lib/domain/games/flip7';
import { isScoreSheet, scrabbleScorer } from '#lib/domain/games/score-sheets';
import { getLocale, messages } from '#lib/i18n/index';
import { translate } from '#lib/i18n/catalog';
import { petanqueEndLabel } from './petanque-labels';
import { yamsScoreLabel } from './yams-labels';

function recordLabel(
  match: MatchRecord,
  command: Extract<AuditEntry['action'], { type: 'record' }>,
  number: Intl.NumberFormat,
) {
  const { values, ownerId } = command;
  const game = match.rulesSnapshot.gameId;
  const owner = (id: string) => participantName(match, id);
  const config = match.settingsSnapshot.engineConfig as { ownerIds: string[] };
  if (isScoreSheet(game)) {
    const { ownerIds } = config;
    const scorer =
      game === 'scrabble' && values.end === 0 ? scrabbleScorer(ownerIds, values) : undefined;
    return translate(getLocale(), 'scoreSheet.history', {
      round: values.round!,
      scores: ownerIds
        .flatMap((id, i) =>
          scorer === undefined || i === scorer
            ? [`${owner(id)} ${number.format(values[`p${i}`]!)}`]
            : [],
        )
        .join(' · '),
    });
  }
  switch (game) {
    case 'petanque':
      return petanqueEndLabel(match, command);
    case 'times-up':
      return messages.timesUp.entry(owner(ownerId), values.kind!, values.points);
    case '6-qui-prend':
      if (values.nextRound) return messages.sixNimmt.nextEntry(values.round! + 1);
      return messages.sixNimmt.entry(owner(ownerId), values.round!, values.points!);
    case 'molkky':
      return messages.molkky.entry(owner(ownerId), values.points!);
    case 'flip-7':
      if (values.nextRound === 1) return messages.skull.nextEntry(values.round!);
      return messages.flip.entry(
        owner(ownerId),
        values.round!,
        flip7Score({
          cards: values.cards!,
          modifiers: values.modifiers!,
          double: values.double!,
          bust: values.bust!,
        }),
      );
    case 'skull-king':
      if (values.nextRound === 1) return messages.skull.nextEntry(values.round!);
      return messages.skull.entry(
        owner(ownerId),
        values.round!,
        values.kind!,
        values.kind === 0 ? values.bid! : values.won!,
      );
    case 'darts':
      if (Object.hasOwn(values, 'nextLeg')) return messages.dartsMatch.nextEntry(owner(ownerId));
      if (Object.hasOwn(values, 'total'))
        return messages.darts.visitEntry(owner(ownerId), values.total!, values.checkout!);
      return messages.darts.entry(owner(ownerId), values.sector!, values.multiplier!);
    case '5000-10000':
      return messages.farkle.entry(
        owner(ownerId),
        values.kind!,
        Object.entries(values)
          .filter(([key]) => /^d[1-6]$/.test(key))
          .map(([, value]) => value)
          .join(' · '),
      );
    case '421':
      if (values.d1 === undefined)
        return messages.four21.tiebreak(
          owner(config.ownerIds[values.best!]!),
          owner(config.ownerIds[values.worst!]!),
        );
      return messages.four21.entry(
        owner(ownerId),
        [values.d1, values.d2, values.d3].join(' · '),
        values.throws!,
      );
    case 'yams':
      return yamsScoreLabel(match, command);
    default:
      return messages.matches.record(
        owner(ownerId),
        Object.values(values)
          .map((value) => number.format(value))
          .join(' · '),
      );
  }
}

export function journalEntryLabel(
  match: MatchRecord,
  { action }: AuditEntry,
  sequence: (id: string) => number,
  number: Intl.NumberFormat,
) {
  switch (action.type) {
    case 'authority_transfer':
      return messages.sharing.transferEntry(participantName(match, action.playerId));
    case 'record':
      return recordLabel(match, action, number);
    case 'correct':
      return messages.matches.correct(
        sequence(action.targetEventId),
        recordLabel(match, action.replacement, number),
      );
    case 'undo':
      return messages.matches.undo(sequence(action.targetEventId));
    default:
      return messages.matches[action.type];
  }
}
