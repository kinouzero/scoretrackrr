import { parseConfig } from '#lib/domain/engine/validation';
import { matchEngineConfig } from '#lib/domain/games/engine';
import { petanqueCommand, petanqueSides } from '#lib/domain/games/petanque';
import { isScoreSheet, scrabbleScorer } from '#lib/domain/games/score-sheets';
import { frameWinner, maxChips } from '#lib/domain/games/table-sheets';
import { createSixNimmtGame } from '#lib/domain/games/six-nimmt';
import { createSkullKingGame, skullCards } from '#lib/domain/games/skull-king';
import { createYamsGame, yamsPossibleScores, yamsScoring } from '#lib/domain/games/yams';
import type { AuditEntry, JournalAction, JournalView } from '#lib/domain/journal';
import { participantName } from '#lib/domain/participants';
import type { MatchRecord } from '#lib/domain/records';
import { scoreSlots } from '#lib/domain/score-slots';
import { formatScore, translate as t } from '#lib/i18n/index';
import { validateRecord } from '#lib/storage/errors';
import { numbers, numeric, range, readFields, select, toggle } from './fields';
import type { Field, Values } from './types';

type Command = Extract<JournalAction, { type: 'record' }>;
interface Edit {
  fields: Field[];
  changes(input: Values): JournalAction[];
}

export function recorded(action: JournalAction) {
  if (action.type === 'correct') return action.replacement;
  if (action.type === 'record') return action;
}

function change(entry: AuditEntry, replacement: Command): JournalAction[] {
  const original = recorded(entry.action)!;
  if (
    original.ownerId === replacement.ownerId &&
    Object.keys(original.values).length === Object.keys(replacement.values).length &&
    Object.entries(original.values).every(([key, n]) => replacement.values[key] === n)
  )
    return [];
  return [{ type: 'correct', targetEventId: entry.event.id, replacement }];
}

function bit(digit: number, index: number) {
  return (digit & (1 << index)) !== 0;
}

function mask(input: Values, prefix: string, count: number) {
  return range(count).reduce(
    (bits, i) => (input[prefix + i] === 'true' ? bits | (1 << i) : bits),
    0,
  );
}

function numericValues(fields: Field[], input: Values) {
  return Object.fromEntries(fields.map(({ id }) => [id, Number(input[id])]));
}

// Keep the game, owner, phase and turn from the actual journal. Unlike fresh
// entry controls, these fields describe a past turn, not the current one.
export function correctionForms(match: MatchRecord, { audit }: JournalView) {
  const { gameId, definition } = match.rulesSnapshot;
  const config = parseConfig(matchEngineConfig(match));
  const ids = config.ownerIds;
  const name = (id: string) => participantName(match, id);
  const sides = ids.map((id, i) => [i, name(id)] as const);
  const groups = new Map<number, Edit>();

  function group(round: number, key: 'points' | 'bid', max: number): Edit {
    const cached = groups.get(round);
    if (cached) return cached;
    const rows = audit
      .flatMap((entry) => {
        const command = !entry.supersededBy && recorded(entry.action);
        if (!command || command.values.round !== round || command.values[key] === undefined)
          return [];
        const index = ids.indexOf(command.ownerId);
        return [{ entry, command, index, field: 'p' + index, original: command.values[key] }];
      })
      .sort((a, b) => a.index - b.index);
    const form: Edit = {
      fields: rows.map(({ field, command, original }) =>
        numeric(field, name(command.ownerId), 0, max, original),
      ),
      changes(input) {
        // Decrease first so a redistribution never exceeds the deck limit
        // between two corrections in the same atomic submission.
        return rows
          .map((row) => ({ ...row, value: Number(input[row.field]) }))
          .sort((a, b) => a.value - a.original - (b.value - b.original))
          .flatMap(({ entry, command, value }) =>
            change(entry, { ...command, values: { ...command.values, [key]: value } }),
          );
      },
    };
    groups.set(round, form);
    return form;
  }

  return (entry: AuditEntry): Edit | undefined => {
    if (entry.supersededBy || match.status === 'cancelled' || match.status === 'draft') return;
    const command = recorded(entry.action);
    if (!command) return;
    const { values, ownerId } = command;
    if (values.nextRound || values.nextLeg) return;
    const edit = (fields: Field[], build: (input: Values) => Command): Edit => ({
      fields,
      changes: (input) => change(entry, build(input)),
    });
    const update = (fields: Field[]) =>
      edit(fields, (input) => ({
        ...command,
        values: { ...values, ...numericValues(fields, input) },
      }));
    const amount = (key: string, label: string, max: number, min = 0) =>
      numeric(key, label, min, max, values[key]!);
    const dice = (n: number) =>
      range(n, 1).map((i) =>
        numbers('d' + i, t('yams.die', { n: i }), range(6, 1), values['d' + i]),
      );

    if (isScoreSheet(gameId)) {
      // Score sheets persist the resulting points, not the original breakdown.
      if (gameId === 'scrabble' && !values.end) {
        const i = scrabbleScorer(ids, values);
        return update([amount('p' + i, name(ids[i]!), 9999)]);
      }
      if (gameId === 'tarot') {
        const fields = ids.map((id, i): Field => ({
          id: 'p' + i,
          label: name(id),
          type: 'text',
          value: formatScore(values['p' + i]!),
        }));
        return edit(fields, (input) => {
          const scores = { ...values };
          for (const { id } of fields) {
            const text = input[id]!;
            validateRecord(/^-?\d+(?:[,.][05])?$/.test(text));
            scores[id] = Number(text.replace(',', '.'));
          }
          return { ...command, values: scores };
        });
      }
      if (gameId === 'scrabble') {
        const fields = ids.map((id, i) => amount('p' + i, name(id), 10000, -9999));
        return edit(fields, (input) => {
          const points = fields.map(({ id }) => Number(input[id]));
          // A blocked game has deductions only. Otherwise the player who
          // finished must gain exactly the points left on the other racks.
          if (points.some((n) => n > 0)) {
            const previous = scoreSlots(audit).find(
              ({ command }) => command?.values.round === values.round! - 1,
            )?.command;
            validateRecord(!!previous);
            const finisher = scrabbleScorer(ids, previous.values);
            validateRecord(
              points.every((n, i) => n <= 0 || i === finisher) &&
                points.reduce((sum, n) => sum + n, 0) === 0,
            );
          }
          return { ...command, values: { ...values, ...numericValues(fields, input) } };
        });
      }
      if (gameId === 'poker') {
        const direction = values.end ? 1 : -1;
        const fields = ids.flatMap((id, i) => {
          const key = 'p' + i,
            amount = direction * values[key]!;
          return amount || values.end
            ? [numeric(key, name(id), values.end ? 0 : 1, maxChips, amount)]
            : [];
        });
        return edit(fields, (input) => ({
          ...command,
          values: {
            ...values,
            ...Object.fromEntries(fields.map(({ id }) => [id, direction * Number(input[id])])),
          },
        }));
      }
      if (gameId === 'snooker') {
        return edit(
          [
            select(
              'conceded',
              t('scoreSheet.conceded'),
              [[-1, t('scoreSheet.none')], ...sides],
              values.conceded,
            ),
            amount('s0', name(ids[0]!), 999),
            amount('s1', name(ids[1]!), 999),
          ],
          (input) => {
            const s0 = Number(input.s0),
              s1 = Number(input.s1),
              conceded = Number(input.conceded);
            const winner = frameWinner(s0, s1, conceded);
            return {
              ...command,
              values: { ...values, s0, s1, conceded, p0: 1 - winner, p1: winner },
            };
          },
        );
      }
      if (
        gameId === 'punto' ||
        gameId === 'trio' ||
        gameId === 'american-pool' ||
        gameId === 'english-pool'
      ) {
        const winner = ids.findIndex((_, i) => values['p' + i] === 1);
        const fields = [
          select(
            'winner',
            t(gameId === 'trio' ? 'scoreSheet.trioWinner' : 'scoreSheet.winner'),
            sides,
            winner,
          ),
        ];
        if (gameId === 'trio') fields.push(toggle('seven', t('scoreSheet.seven'), !!values.seven));
        return edit(fields, (input) => ({
          ...command,
          values: {
            ...values,
            ...Object.fromEntries(ids.map((_, i) => ['p' + i, Number(i === Number(input.winner))])),
            ...(gameId === 'trio' ? { seven: Number(input.seven === 'true') } : {}),
          },
        }));
      }
      if (gameId === 'ticket-to-ride' || gameId === 'azul' || gameId === 'splendor') {
        const trains = gameId === 'ticket-to-ride';
        const criterion = t(
          trains
            ? 'scoreSheet.completed'
            : gameId === 'azul'
              ? 'scoreSheet.rows'
              : 'scoreSheet.developments',
        );
        return update(
          ids.flatMap((id, i) => [
            amount('p' + i, name(id) + ' · ' + t('scoreSheet.points'), 10000, trains ? -999 : 0),
            amount('t' + i, name(id) + ' · ' + criterion, trains ? 30 : gameId === 'azul' ? 5 : 90),
            ...(trains ? [amount('l' + i, name(id) + ' · ' + t('scoreSheet.pathFlag'), 1)] : []),
          ]),
        );
      }
      const singleWinner = gameId === 'uno' || gameId === 'dominoes' || gameId === 'rummy';
      // Older sheets can hold points for several players. Never discard them
      // by forcing such a row into the current winner-only form.
      if (
        singleWinner &&
        ids.every((_, i) => values['p' + i]! >= 0) &&
        ids.filter((_, i) => values['p' + i]! > 0).length <= 1
      ) {
        const winner = Math.max(
          0,
          ids.findIndex((_, i) => values['p' + i]! > 0),
        );
        return edit(
          [
            select('winner', t('scoreSheet.winner'), sides, winner),
            numeric('points', t('scoreSheet.points'), 0, 10000, values['p' + winner]),
          ],
          (input) => ({
            ...command,
            values: {
              ...values,
              ...Object.fromEntries(
                ids.map((_, i) => ['p' + i, i === Number(input.winner) ? Number(input.points) : 0]),
              ),
            },
          }),
        );
      }
      const min =
        gameId === 'skyjo'
          ? -24
          : gameId === 'qwixx'
            ? -20
            : gameId === 'seven-wonders'
              ? -6
              : singleWinner
                ? -10000
                : 0;
      const max = gameId === 'skyjo' ? 288 : gameId === 'qwixx' ? 312 : 10000;
      return update(ids.map((id, i) => amount('p' + i, name(id), max, min)));
    }

    switch (gameId) {
      case 'petanque': {
        const camps = petanqueSides(match);
        const count = Number(match.settingsSnapshot.boulesPerPlayer);
        const max = camps.map((s) => s.playerIds.length * count);
        if (values.kind === 2) {
          return edit(
            camps.map((s, i) =>
              amount(
                i === 0 ? 'remainingFirst' : 'remainingSecond',
                t('petanque.remaining', { name: s.name }),
                max[i]!,
              ),
            ),
            (input) =>
              petanqueCommand(
                {
                  type: 'dead_jack',
                  remaining: [Number(input.remainingFirst), Number(input.remainingSecond)],
                },
                camps,
                count,
              ),
          );
        }
        return edit(
          [
            select(
              'side',
              t('petanque.scoringTeam'),
              camps.map((s) => [s.id, s.name]),
              ownerId,
            ),
            amount('points', t('petanque.normal'), Math.max(...max)),
          ],
          (input) =>
            petanqueCommand(
              Number(input.points) === 0
                ? { type: 'void' }
                : { type: 'points', teamId: input.side!, points: Number(input.points) },
              camps,
              count,
            ),
        );
      }
      case 'molkky':
        return update([amount('points', t('molkky.points'), 12)]);
      case 'times-up':
        if (values.kind !== 2) return;
        return update([amount('points', t('timesUp.points'), Number(definition.cardCount))]);
      case '6-qui-prend':
        return group(
          values.round!,
          'points',
          createSixNimmtGame(definition).roundLimit(ids.length),
        );
      case 'skull-king': {
        const game = createSkullKingGame(definition);
        const cards = skullCards(values.round!, ids.length, game.options);
        if (values.kind === 0) return group(values.round!, 'bid', cards);
        return update([
          amount('won', t('skull.won'), cards),
          ...Object.entries(game.captureCaps).map(([field, max]) =>
            amount(field, t('skull.bonusFields.' + field), field === 'loot' ? 2 : max),
          ),
        ]);
      }
      case 'flip-7':
        return edit(
          [
            toggle('bust', t('flip.recordBust'), !!values.bust),
            ...range(13).map((i) =>
              toggle('card' + i, t('flip.cards') + ' · ' + i, bit(values.cards!, i)),
            ),
            ...range(5).map((i) => toggle('mod' + i, '+' + (i + 1) * 2, bit(values.modifiers!, i))),
            toggle('double', t('flip.double'), !!values.double),
          ],
          (input) => {
            const bust = input.bust === 'true';
            return {
              ...command,
              values: {
                round: values.round!,
                bust: Number(bust),
                cards: bust ? 0 : mask(input, 'card', 13),
                modifiers: bust ? 0 : mask(input, 'mod', 5),
                double: Number(!bust && input.double === 'true'),
              },
            };
          },
        );
      case 'darts':
        if (values.total !== undefined)
          return edit(
            [
              amount('total', t('darts.perVisit'), 180),
              ...(definition.doubleOut
                ? [toggle('checkout', t('darts.doubleFinish'), !!values.checkout)]
                : []),
            ],
            (input) => ({
              ...command,
              values: { total: Number(input.total), checkout: Number(input.checkout === 'true') },
            }),
          );
        return update([
          select(
            'sector',
            t('darts.sector'),
            [
              ...range(20, 1).map((n) => [n, String(n)] as const),
              [25, t('darts.bull')],
              [0, t('darts.miss')],
            ],
            values.sector,
          ),
          select(
            'multiplier',
            t('darts.multiplier'),
            range(3).map((i) => [i + 1, t('darts.multipliers.' + i)]),
            values.multiplier,
          ),
        ]);
      case '421':
        if (values.best !== undefined)
          return update([
            select('best', t('four21.best'), sides, values.best),
            select('worst', t('four21.worst'), sides, values.worst),
          ]);
        return update([
          ...dice(3),
          numbers('throws', t('four21.throws'), [1, 2, 3], values.throws),
        ]);
      case '5000-10000': {
        if (values.kind !== 0) return;
        const faces = dice(Object.keys(values).length - 2);
        return edit(
          faces.flatMap((field, i) => [
            field,
            toggle('keep' + i, t('farkle.keep', { die: i + 1 }), bit(values.keep!, i)),
          ]),
          (input) => ({
            ...command,
            values: {
              kind: 0,
              ...numericValues(faces, input),
              keep: mask(input, 'keep', faces.length),
            },
          }),
        );
      }
      case 'yams': {
        const game = createYamsGame(definition);
        const category = values.category!;
        if (values.d1 === undefined)
          return update([
            numbers(
              'points',
              t('yams.points'),
              yamsPossibleScores(category, yamsScoring(game.definition)),
              values.points,
            ),
          ]);
        const faces = dice(5);
        return edit(faces, (input) => {
          // A joker depends on the boxes already filled when these dice were rolled.
          let state = game.initialState(config);
          for (const slot of scoreSlots(audit)) {
            if (slot.revisionId === entry.event.id) break;
            if (!slot.command) continue;
            for (const event of game.decide(state, slot.command, config))
              state = game.evolve(state, event, config);
          }
          const roll = numericValues(faces, input);
          const result = game.scoreRoll(state, ownerId, category, Object.values(roll), config);
          validateRecord(result.allowed);
          return { ...command, values: { category, points: result.points, ...roll } };
        });
      }
    }
  };
}

export function corrections(
  match: MatchRecord,
  view: JournalView,
  sequence: number,
  input: Values,
) {
  validateRecord(Number.isSafeInteger(sequence) && sequence > 0 && sequence <= view.audit.length);
  const form = correctionForms(match, view)(view.audit[sequence - 1]!);
  validateRecord(!!form && !!input && typeof input === 'object' && !Array.isArray(input));
  validateRecord(Object.keys(input).every((key) => form.fields.some((field) => field.id === key)));
  const changes = form.changes(readFields(form.fields, input));
  validateRecord(changes.length > 0);
  return changes;
}
