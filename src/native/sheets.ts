import { isTableSheet } from '#lib/domain/games/table-sheets';
import { tableSheetPanel } from './table-sheets';
import { EngineError } from '#lib/domain/engine/types';
import {
  type ScoreSheetId,
  scoreSheetSpec,
  cleverPoints,
  qwixxPoints,
  scrabbleScorer,
  skyjoPoints,
  tarotPoints,
  wondersScience,
} from '#lib/domain/games/score-sheets';
import { scoreSlots } from '#lib/domain/score-slots';
import {
  button,
  numeric,
  numbers,
  record,
  roundLabel,
  select,
  toggle,
  type Context,
  type Panel,
} from './fields';
import type { Field, Values } from './types';

const columns = {
  'seven-wonders': [
    'wonders',
    'coins',
    'military',
    'civilian',
    'tablet',
    'compass',
    'gear',
    'commerce',
    'guilds',
  ],
  qwixx: ['red', 'yellow', 'green', 'blue', 'penalties'],
  clever: ['yellow', 'blue', 'green', 'orange', 'purple', 'foxes'],
} as const;

export function sheetPanel(ctx: Context, game: ScoreSheetId): Panel {
  const {
    name,
    config: { ownerIds: ids },
    view,
    t,
    lang,
  } = ctx;
  const n = ids.length;
  const spec = scoreSheetSpec(game);
  const turn = view.state.eventCount % n;
  const panel: Panel = {
    actions: [],
    round: spec.final ? t('scoreSheet.final') : roundLabel(lang, view.state.eventCount + 1),
    hint: t(`scoreSheet.${game}.hint`),
  };
  if (isTableSheet(game)) return tableSheetPanel(ctx, game, panel);
  const participants = ids.map((id, i) => [i, name(id)] as const);
  const rows = (min = 0, max = 9999) => ids.map((id, i) => numeric('p' + i, name(id), min, max, 0));
  const points = (v: Values) => ids.map((_, i) => Number(v['p' + i]));
  const award = (i: number, amount: number) => ids.map((_, index) => (index === i ? amount : 0));

  function add(fields: Field[], calculate: (values: Values) => number[], final = false) {
    if (!spec.final && !spec.target && !final && game !== 'scrabble')
      fields.push(toggle('end', t('scoreSheet.last')));
    panel.actions.push(
      button(
        final ? 'finish' : 'score',
        t(final || spec.final ? 'scoreSheet.saveFinal' : 'scoreSheet.save'),
        fields,
        (v) => {
          const scores = calculate(v);
          return [
            record(ids[0]!, {
              round: view.state.eventCount + 1,
              end: Number(final || v.end === 'true'),
              ...Object.fromEntries(scores.map((score, i) => ['p' + i, score])),
            }),
          ];
        },
      ),
    );
  }

  switch (game) {
    case 'seven-wonders':
    case 'clever':
    case 'qwixx': {
      const keys = columns[game];
      add(
        ids.flatMap((id, i) =>
          keys.map((key) =>
            numeric(
              `p${i}_${key}`,
              name(id) + ' · ' + t(`scoreSheet.${key}`),
              key === 'military' ? -6 : 0,
              game === 'qwixx' ? (key === 'penalties' ? 4 : 12) : key === 'foxes' ? 5 : 9999,
              0,
            ),
          ),
        ),
        (v) =>
          ids.map((_, i) => {
            const field = (key: string) => Number(v[`p${i}_${key}`]);
            if (game === 'qwixx')
              return qwixxPoints(keys.slice(0, 4).map(field), field('penalties'));
            if (game === 'clever') return cleverPoints(keys.slice(0, 5).map(field), field('foxes'));
            return (
              field('wonders') +
              Math.floor(field('coins') / 3) +
              field('military') +
              field('civilian') +
              wondersScience(['tablet', 'compass', 'gear'].map(field)) +
              field('commerce') +
              field('guilds')
            );
          }),
      );
      break;
    }
    case 'tarot': {
      const fields = [select('taker', t('scoreSheet.taker'), participants)];
      if (n === 5)
        fields.push(
          select('partner', t('scoreSheet.partner'), [[-1, t('scoreSheet.none')], ...participants]),
        );
      add(
        [
          ...fields,
          numbers('bouts', t('scoreSheet.bouts'), [0, 1, 2, 3]),
          select(
            'contract',
            t('scoreSheet.contract'),
            ([1, 2, 4, 6] as const).map((m) => [m, t(`scoreSheet.contract${m}`)]),
          ),
          numeric('cardPoints', t('scoreSheet.cardPoints'), 0, 91),
          toggle('half', '+ ½'),
          numeric('bonuses', t('scoreSheet.bonuses'), -1000, 1000, 0),
        ],
        (v) => {
          const taker = Number(v.taker),
            partner = Number(v.partner ?? -1);
          const cards = Number(v.cardPoints) + (v.half === 'true' ? 0.5 : 0);
          if (taker === partner || cards > 91) throw new EngineError('invalid_command');
          return tarotPoints(
            n,
            taker,
            partner,
            cards,
            Number(v.bouts),
            Number(v.contract),
            Number(v.bonuses),
          );
        },
      );
      break;
    }
    case 'skyjo':
      add([select('closer', t('scoreSheet.closer'), participants), ...rows(-24, 144)], (v) => {
        const scores = points(v),
          closer = Number(v.closer);
        const lowest = Math.min(...scores.filter((_, i) => i !== closer));
        return scores.map((value, i) => skyjoPoints(value, lowest, closer === i));
      });
      break;
    case 'scrabble': {
      panel.active = ids[turn]!;
      add([numeric('points', t('scoreSheet.points'), 0, 9999)], (v) =>
        award(turn, Number(v.points)),
      );
      const last = scoreSlots(view.audit)
        .filter((slot) => slot.command)
        .at(-1)?.command;
      if (last) {
        const finisher = scrabbleScorer(ids, last.values);
        add(
          [toggle('blocked', t('scoreSheet.blocked')), ...rows()],
          (v) => {
            const left = points(v);
            const bonus = left.reduce((sum, value, i) => sum + (i === finisher ? 0 : value), 0);
            return left.map((points, i) =>
              v.blocked !== 'true' && i === finisher ? bonus : -points,
            );
          },
          true,
        );
      }
      break;
    }
    case 'uno':
      add(
        [
          select('winner', t('scoreSheet.winner'), participants),
          ...(['numbers', 'actions', 'wilds', 'drawColor'] as const).map((key) =>
            numeric(key, t(`scoreSheet.${key}`), 0, key === 'numbers' ? 900 : 108),
          ),
        ],
        (v) =>
          award(
            Number(v.winner),
            Number(v.numbers) +
              20 * Number(v.actions) +
              50 * Number(v.wilds) +
              60 * Number(v.drawColor),
          ),
      );
      break;
    case 'dominoes':
    case 'rummy':
      add([select('winner', t('scoreSheet.winner'), participants), ...rows()], (v) => {
        const winner = Number(v.winner);
        return award(
          winner,
          points(v).reduce((sum, value, i) => sum + (i === winner ? 0 : value), 0),
        );
      });
      break;
    case 'belote':
      add(rows(), points);
  }
  return panel;
}
