import {
  caboPoints,
  frameWinner,
  maxChips,
  type TableSheetId,
  type SheetState,
} from '#lib/domain/games/table-sheets';
import { button, numeric, record, select, toggle, type Context, type Panel } from './fields';
import type { Values } from './types';

const columns = {
  carcassonne: { track: 999, roads: 99, cities: 199, monasteries: 99, farms: 99 },
  azul: { track: 999, rows: 5, columns: 5, colors: 5 },
  'ticket-to-ride': { routes: 999, ticketsWon: 999, ticketsLost: 999, completed: 30, longest: 1 },
  splendor: { prestige: 99, nobles: 5, developments: 90 },
} as const;

export function tableSheetPanel(ctx: Context, game: TableSheetId, panel: Panel): Panel {
  const {
    config: { ownerIds: ids },
    name,
    t,
    view: { state },
  } = ctx;
  const round = state.eventCount + 1;
  const participants = ids.map((id, i) => [i, name(id)] as const);
  const optional = [[-1, t('scoreSheet.none')], ...participants] as const;
  const scores = (v: Values) => ids.map((_, i) => Number(v['p' + i]));
  const save = (points: number[], extra: Record<string, number> = {}, end = false) => [
    record(ids[0]!, {
      round,
      end: Number(end),
      ...Object.fromEntries(points.map((p, i) => ['p' + i, p])),
      ...extra,
    }),
  ];
  const award = (i: number, amount = 1) => ids.map((_, index) => (index === i ? amount : 0));
  const last = toggle('end', t('scoreSheet.last'));

  switch (game) {
    case 'carcassonne':
    case 'azul':
    case 'ticket-to-ride':
    case 'splendor': {
      const fields = ids.flatMap((id, i) =>
        Object.entries(columns[game]).map(([key, max]) => {
          const fieldId = `p${i}_${key}`;
          const label = name(id) + ' · ' + t(`scoreSheet.${key}` as Parameters<typeof t>[0]);
          return key === 'longest' ? toggle(fieldId, label) : numeric(fieldId, label, 0, max);
        }),
      );
      panel.actions.push(
        button('score', t('scoreSheet.saveFinal'), fields, (v) => {
          const extra: Record<string, number> = {};
          const points = ids.map((_, i) => {
            const field = (key: string) => Number(v[`p${i}_${key}`]);
            switch (game) {
              case 'carcassonne':
                return (
                  field('track') +
                  field('roads') +
                  field('cities') +
                  field('monasteries') +
                  3 * field('farms')
                );
              case 'azul':
                extra['t' + i] = field('rows');
                return (
                  field('track') + 2 * field('rows') + 7 * field('columns') + 10 * field('colors')
                );
              case 'splendor':
                extra['t' + i] = field('developments');
                return field('prestige') + 3 * field('nobles');
              case 'ticket-to-ride': {
                extra['t' + i] = field('completed');
                const longest = Number(v[`p${i}_longest`] === 'true');
                extra['l' + i] = longest;
                return field('routes') + field('ticketsWon') - field('ticketsLost') + 10 * longest;
              }
            }
          });
          return save(points, extra);
        }),
      );
      break;
    }
    case 'cabo': {
      const { resets } = state as SheetState;
      if (resets)
        panel.details = Object.fromEntries(
          ids.flatMap((id, i) => (resets & (1 << i) ? [[id, t('scoreSheet.resetUsed')]] : [])),
        );
      panel.actions.push(
        button(
          'score',
          t('scoreSheet.save'),
          [
            select('caller', t('scoreSheet.caller'), optional),
            select('special', t('scoreSheet.special'), optional),
            ...ids.map((id, i) => numeric('p' + i, name(id), 0, 999)),
          ],
          (v) => save(caboPoints(scores(v), Number(v.caller), Number(v.special))),
        ),
      );
      break;
    }
    case 'poker': {
      if (state.status === 'finished') {
        panel.round = t('scoreSheet.netChips');
        panel.hint = '';
        break;
      }
      const total = ids.reduce((n, id) => n - state.totals[id]!, 0);
      panel.round = t('scoreSheet.tableChips', { total });
      if (!state.eventCount) {
        panel.hint = t('scoreSheet.buyInHint');
        panel.actions.push(
          button(
            'score',
            t('scoreSheet.buyIn'),
            ids.map((id, i) => numeric('p' + i, name(id), 1, maxChips, 100)),
            (v) => save(scores(v).map((n) => -n)),
          ),
        );
      } else {
        if (total < maxChips)
          panel.actions.push(
            button(
              'rebuy',
              t('scoreSheet.rebuy'),
              [
                select('buyer', t('scoreSheet.buyer'), participants),
                numeric('chips', t('scoreSheet.chips'), 1, maxChips - total),
              ],
              (v) => save(award(Number(v.buyer), -Number(v.chips))),
            ),
          );
        panel.actions.push(
          button(
            'finish',
            t('scoreSheet.cashOut'),
            ids.map((id, i) => numeric('p' + i, name(id), 0, total)),
            (v) => save(scores(v), {}, true),
          ),
        );
      }
      break;
    }
    case 'snooker':
      panel.actions.push(
        button(
          'score',
          t('scoreSheet.saveFrame'),
          [
            select('conceded', t('scoreSheet.conceded'), optional),
            numeric('s0', name(ids[0]!), 0, 999, 1),
            numeric('s1', name(ids[1]!), 0, 999),
            last,
          ],
          (v) => {
            const s0 = Number(v.s0),
              s1 = Number(v.s1),
              conceded = Number(v.conceded);
            return save(
              award(frameWinner(s0, s1, conceded)),
              { s0, s1, conceded },
              v.end === 'true',
            );
          },
        ),
      );
      break;
    case 'punto':
    case 'trio':
    case 'english-pool':
    case 'american-pool': {
      const fields = [
        select(
          'winner',
          game === 'trio' ? t('scoreSheet.trioWinner') : t('scoreSheet.winner'),
          participants,
        ),
      ];
      if (game === 'trio') fields.push(toggle('seven', t('scoreSheet.seven')));
      if (game === 'english-pool' || game === 'american-pool') fields.push(last);
      panel.actions.push(
        button('score', t('scoreSheet.save'), fields, (v) =>
          save(
            award(Number(v.winner)),
            game === 'trio' ? { seven: Number(v.seven === 'true') } : {},
            v.end === 'true',
          ),
        ),
      );
      break;
    }
  }
  return panel;
}
