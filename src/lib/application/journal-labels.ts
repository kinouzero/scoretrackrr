import type { AuditEntry } from '#lib/domain/journal';
import type { MatchRecord } from '#lib/domain/records';
import { participantName } from '#lib/domain/participants';
import { farkleScore } from '#lib/domain/games/farkle';
import { flip7Score } from '#lib/domain/games/flip7';
import { isScoreSheet, scrabbleScorer } from '#lib/domain/games/score-sheets';
import { formatScore, translate, messages } from '#lib/i18n/index';
import { petanqueEndLabel } from './petanque-labels';
import { yamsScoreLabel } from './yams-labels';

function recordLabel(
  match: MatchRecord,
  command: Extract<AuditEntry['action'], { type: 'record' }>,
  score?: AuditEntry['score'],
) {
  const { values, ownerId } = command;
  const game = match.rulesSnapshot.gameId;
  const owner = (id: string) => participantName(match, id);
  const config = match.settingsSnapshot.engineConfig as { ownerIds: string[] };
  if (isScoreSheet(game)) {
    const { ownerIds } = config;
    if (game === 'snooker') {
      return translate('scoreSheet.frameHistory', {
        round: values.round!,
        scores: ownerIds.map((id, i) => owner(id) + ' ' + values['s' + i]).join(' · '),
        winner: owner(ownerIds[values.p0 ? 0 : 1]!),
      });
    }
    if (game === 'poker') {
      const kind = values.end ? 'cashOuts' : values.round === 1 ? 'buyIns' : 'rebuys';
      return [
        translate('scoreSheet.' + kind),
        ...ownerIds.flatMap((id, i) => {
          const score = Math.abs(values['p' + i]!);
          return score || values.end ? [owner(id) + ' ' + formatScore(score)] : [];
        }),
      ].join(' · ');
    }
    if (game === 'trio' && values.seven) {
      return (
        owner(ownerIds.find((_, i) => values['p' + i])!) + ' · ' + translate('scoreSheet.seven')
      );
    }
    const scorer =
      game === 'scrabble' && values.end === 0 ? scrabbleScorer(ownerIds, values) : undefined;
    return translate('scoreSheet.history', {
      round: values.round!,
      scores: ownerIds
        .flatMap((id, i) =>
          scorer === undefined || i === scorer
            ? [`${owner(id)} ${formatScore(values[`p${i}`]!)}`]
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
      if (score && score.delta !== values.points) {
        return translate(values.points === 0 ? 'history.molkkyEliminated' : 'history.molkkyReset', {
          name: owner(ownerId),
          points: values.points!,
          total: score.total,
        });
      }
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
        values.bust!,
      );
    case 'skull-king': {
      if (values.nextRound === 1) return messages.skull.nextEntry(values.round!);
      const { round, kind, bid, won, ...captures } = values;
      const entry = messages.skull.entry(owner(ownerId), round!, kind!, (bid ?? won)!);
      return [
        entry,
        ...Object.entries(captures).flatMap(([field, count]) =>
          count ? [`${translate(`skull.bonusFields.${field}`)} × ${count}`] : [],
        ),
        ...(kind === 1 && score
          ? [
              translate('history.roundScore', {
                points: (score.delta > 0 ? '+' : '') + formatScore(score.delta),
              }),
            ]
          : []),
      ].join(' · ');
    }
    case 'darts': {
      if (Object.hasOwn(values, 'nextLeg')) return messages.dartsMatch.nextEntry(owner(ownerId));
      if (match.rulesSnapshot.definition.engine === 'cricket')
        return translate('cricket.entry', {
          name: owner(ownerId),
          sector: values.sector!,
          multiplier: values.multiplier!,
        });
      const line = Object.hasOwn(values, 'total')
        ? messages.darts.visitEntry(owner(ownerId), values.total!, values.checkout!)
        : messages.darts.entry(owner(ownerId), values.sector!, values.multiplier!);
      const points = values.total ?? values.sector! * values.multiplier!;
      return score && points > 0 && score.delta >= 0
        ? translate('history.bust', { line, total: score.total })
        : line;
    }
    case '5000-10000': {
      if (values.kind === 1) return messages.farkle.entry(owner(ownerId), 1, '', '', score?.delta);
      const dice = [1, 2, 3, 4, 5, 6].map((i) => values['d' + i]).filter((n) => n !== undefined);
      const kept = dice.filter((_, i) => values.keep! & (1 << i));
      return messages.farkle.entry(
        owner(ownerId),
        0,
        dice.join(' · '),
        kept.join(' · '),
        kept.length ? farkleScore(kept)! : 0,
      );
    }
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
    case 'yams': {
      const line = yamsScoreLabel(match, command);
      const bonus = score ? score.delta - values.points! : 0;
      return bonus > 0 ? translate('history.bonus', { line, bonus }) : line;
    }
    default:
      return messages.matches.record(
        owner(ownerId),
        Object.values(values)
          .map((value) => String(value))
          .join(' · '),
      );
  }
}

export function journalEntryLabel(
  match: MatchRecord,
  { action, targetSequence, score }: AuditEntry,
) {
  switch (action.type) {
    case 'authority_transfer':
      return messages.sharing.transferEntry(participantName(match, action.playerId));
    case 'record':
      return recordLabel(match, action, score);
    case 'correct':
      return messages.matches.correct(
        targetSequence!,
        recordLabel(match, action.replacement, score),
      );
    case 'undo':
      return messages.matches.undo(targetSequence!);
    default:
      return messages.matches[action.type];
  }
}
