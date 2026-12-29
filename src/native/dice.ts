import { EngineError } from '#lib/domain/engine/types';
import { type FarkleState } from '#lib/domain/games/farkle';
import { type Four21State, four21Extremes } from '#lib/domain/games/four21';
import {
  createYamsGame,
  yamsCategories,
  yamsPossibleScores,
  yamsScoring,
  yamsTotals,
} from '#lib/domain/games/yams';
import {
  button,
  numbers,
  numeric,
  range,
  record,
  roundLabel,
  select,
  toggle,
  type Context,
  type Panel,
} from './fields';
import type { Values } from './types';

const diceFields = (n: number, ctx: Context) =>
  range(n, 1).map((i) => numbers('d' + i, ctx.t('yams.die', { n: i }), range(6, 1)));
const diceValues = (n: number, v: Values) =>
  Object.fromEntries(range(n, 1).map((i) => ['d' + i, Number(v['d' + i])]));

export function farkle(ctx: Context): Panel {
  const {
    view,
    t,
    config: { ownerIds: ids },
    match,
  } = ctx;
  const { remaining, running, turn, totals } = view.state as FarkleState;
  const active = ids[turn]!;
  const rules = match.rulesSnapshot.definition;
  const fields = diceFields(remaining, ctx).flatMap((f, i) => [
    f,
    toggle('keep' + i, t('farkle.keep', { die: i + 1 })),
  ]);
  const actions = [
    button('roll', t('farkle.record'), fields, (v) => {
      const keep = range(remaining).reduce(
        (bits, i) => bits | (v['keep' + i] === 'true' ? 1 << i : 0),
        0,
      );
      return [record(active, { kind: 0, keep, ...diceValues(remaining, v) })];
    }),
  ];
  if (running > 0 && (totals[active] !== 0 || running >= Number(rules.entry)))
    actions.push(button('bank', t('farkle.bank'), [], () => [record(active, { kind: 1 })]));
  return {
    actions,
    active,
    round: t('farkle.atRisk') + ' · ' + running,
    hint: [
      t('farkle.diceLeft') + ' ' + remaining,
      totals[active] === 0 && running < Number(rules.entry)
        ? t('farkle.entryNeeded', { points: Number(rules.entry) - running })
        : t('farkle.chooseHint'),
    ].join(' · '),
  };
}

export function four21(ctx: Context): Panel {
  const {
    view,
    t,
    config: { ownerIds: ids },
    name,
  } = ctx;
  const state = view.state as Four21State;
  const { hands, starter, pot, phase } = state;
  const panel: Panel = {
    actions: [],
    round: t('four21.phase', { phase, pot }),
    hint: t('four21.ruleSummary'),
    details: Object.fromEntries(hands.map((h) => [h.ownerId, h.dice.join(' · ')])),
  };
  if (hands.length === ids.length) {
    const { best, worst } = four21Extremes(state);
    const choices = (sides: string[]) => sides.map((id) => [ids.indexOf(id), name(id)] as const);
    panel.actions.push(
      button(
        'resolve',
        t('four21.confirm'),
        [
          select('best', t('four21.best'), choices(best)),
          select(
            'worst',
            t('four21.worst'),
            choices(worst),
            ids.indexOf(worst.find((id) => id !== best[0])!),
          ),
        ],
        (v) => [record(ids[starter]!, { best: Number(v.best), worst: Number(v.worst) })],
      ),
    );
    return panel;
  }
  const active = ids[(starter + hands.length) % ids.length]!;
  const fields = diceFields(3, ctx);
  if (phase === 'discharge')
    fields.push(numbers('throws', t('four21.throws'), range(hands[0]?.throws ?? 3, 1)));
  panel.active = active;
  panel.actions.push(
    button('roll', t('four21.record'), fields, (v) => [
      record(active, { ...diceValues(3, v), throws: Number(v.throws ?? 1) }),
    ]),
  );
  return panel;
}

export function yams(ctx: Context): Panel {
  const { view, t, config, match, lang } = ctx;
  const game = createYamsGame(match.rulesSnapshot.definition);
  const active = game.getActiveOwner(view.state, config);
  const grid = game.getGrid(view.state, config);
  const options = yamsScoring(game.definition);
  const category = (index: number) =>
    t(`yams.categories.${index}` as Extract<Parameters<typeof t>[0], `yams.categories.${number}`>);
  const details = Object.fromEntries(
    config.ownerIds.map((id) => {
      const row = grid[id]!;
      const total = yamsTotals(row, options.upperBonus);
      const extras = game.getExtraBonus(view.state, id, config);
      const filled = row.flatMap((points, i) =>
        points === null ? [] : [category(i) + ' ' + points],
      );
      return [
        id,
        [
          filled.length + '/13',
          ...(options.upperBonus
            ? [t('yams.upper') + ' ' + total.upper + (total.bonus ? ' +' + total.bonus : '')]
            : []),
          ...(extras ? [t('yams.extraYamsTotal') + ' +' + extras] : []),
          ...filled,
        ].join(' · '),
      ];
    }),
  );
  const panel: Panel = {
    actions: [],
    active,
    details,
    grid,
    categories: yamsCategories.map((_, i) => category(i)),
    hint: t('ruleGuide.yams.turns'),
    round:
      roundLabel(
        lang,
        Math.min(13, Math.floor(view.state.eventCount / config.ownerIds.length) + 1),
      ) + ' / 13',
  };
  if (!active) return panel;
  const choices = yamsCategories.flatMap((_, i) =>
    grid[active]![i] === null ? [[i, category(i)] as const] : [],
  );
  const field = select('category', t('yams.category'), choices);
  const scoresByCategory = Object.fromEntries(
    choices.map(([i]) => [i, yamsPossibleScores(i, options)]),
  );
  // A zero scratches the selected cell. Require an explicit choice, even for zero.
  const points = {
    ...numeric('points', t('yams.points'), 0, Math.max(...Object.values(scoresByCategory).flat())),
    value: '',
    scoresByCategory,
  };
  panel.actions.push(
    button('dice', t('yams.assisted'), [field, ...diceFields(5, ctx)], (v) => {
      const index = Number(v.category),
        dice = diceValues(5, v);
      const result = game.scoreRoll(view.state, active, index, Object.values(dice), config);
      if (!result.allowed) throw new EngineError('invalid_command');
      return [record(active, { category: index, points: result.points, ...dice })];
    }),
    button('score', points.label, [field, points], (v) => {
      const score = Number(v.points);
      if (!scoresByCategory[v.category!]?.includes(score)) throw new EngineError('invalid_command');
      return [record(active, { category: Number(v.category), points: score })];
    }),
  );
  return panel;
}
