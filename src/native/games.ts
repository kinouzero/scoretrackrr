import type { JournalAction, JournalView } from '#lib/domain/journal';
import type { MatchRecord } from '#lib/domain/records';
import { EngineError } from '#lib/domain/engine/types';
import { parseConfig } from '#lib/domain/engine/validation';
import { matchEngineConfig } from '#lib/domain/games/engine';
import { petanqueCommand, petanqueProgress, petanqueSides } from '#lib/domain/games/petanque';
import { type MolkkyState } from '#lib/domain/games/molkky';
import { isScoreSheet } from '#lib/domain/games/score-sheets';
import { type TimesUpState, timerClock, timerRemaining } from '#lib/domain/games/times-up';
import { activeTeamPlayer } from '#lib/domain/team-turn';
import { dartsPanel } from './board';
import { flip, penalties, skull } from './cards';
import { farkle, four21, yams } from './dice';
import {
  button,
  labels,
  numeric,
  readFields,
  record,
  select,
  type Context,
  type Panel,
} from './fields';
import { sheetPanel } from './sheets';
import type { Action, Lang, Values } from './types';
export { gameOptions, setup } from './options';

function petanque(ctx: Context): Panel {
  const { match, t, view, name } = ctx;
  const { nextThrowOwnerId, active } = petanqueProgress(match, view.audit);
  const sides = petanqueSides(match);
  const count = Number(match.settingsSnapshot.boulesPerPlayer);
  const max = (i: number) => sides[i]!.playerIds.length * count;
  const actions = [
    button(
      'points',
      t('petanque.record'),
      [
        select(
          'side',
          t('petanque.scoringTeam'),
          sides.map((s) => [s.id, s.name]),
          nextThrowOwnerId,
        ),
        numeric('points', t('petanque.normal'), 1, Math.max(...sides.map((_, i) => max(i)))),
      ],
      (v) => [
        petanqueCommand(
          { type: 'points', teamId: v.side!, points: Number(v.points) },
          sides,
          count,
        ),
      ],
    ),
    button('void', t('petanque.void'), [], () => [petanqueCommand({ type: 'void' }, sides, count)]),
  ];
  if (sides.length === 2)
    actions.push(
      button(
        'dead',
        t('petanque.dead'),
        sides.map((s, i) => numeric('p' + i, t('petanque.remaining', { name: s.name }), 0, max(i))),
        (v) => [
          petanqueCommand(
            { type: 'dead_jack', remaining: [Number(v.p0), Number(v.p1)] },
            sides,
            count,
          ),
        ],
      ),
    );
  return {
    actions,
    active: nextThrowOwnerId,
    round: t('petanque.end', { count: active.length + 1 }),
    hint:
      t('petanque.target') +
      ' ' +
      match.settingsSnapshot.target +
      ' · ' +
      t('petanque.nextThrow', { name: name(nextThrowOwnerId) }),
  };
}

function molkky({ view, config, t }: Context): Panel {
  const { eventCount, turn, misses, totals } = view.state as MolkkyState;
  const active = config.ownerIds[turn]!;
  const details = Object.fromEntries(
    config.ownerIds.map((id) => [
      id,
      misses[id] === 3 ? t('molkky.out') : t('native.misses', { count: misses[id]! }),
    ]),
  );
  const n = 50 - totals[active]!;
  const tips = [
    n === 1
      ? t('molkky.finishOne')
      : n <= 12
        ? t('molkky.finish', { n })
        : n <= 24
          ? t('molkky.setup', { n, next: n - 12 })
          : t('molkky.advance', { n, total: totals[active]! + 12 }),
  ];
  if (n < 12) tips.push(t('molkky.risk', { n }));
  if (misses[active] === 2) tips.unshift(t('molkky.lastChance'));
  return {
    active,
    details,
    round: t('native.throw', { number: eventCount + 1 }),
    hint: view.projection.status === 'in_progress' ? tips.join(' ') : '',
    actions: [
      button('score', t('molkky.record'), [numeric('points', t('molkky.points'), 0, 12)], (v) => [
        record(active, { turn: eventCount, points: Number(v.points) }),
      ]),
    ],
  };
}

export function cardsHint(lang: Lang, cards: number, expired: boolean) {
  const t = labels(lang);
  return t('timesUp.cards', { n: cards }) + (expired ? ' · ' + t('timesUp.expired') : '');
}

function timesUp({ view, config, t, match, lang }: Context): Panel {
  const state = view.state as TimesUpState;
  const { cards, turn, deadline, round } = state;
  const phase =
    t('timesUp.round', { n: round }) + ' · ' + t(`timesUp.phases.${(round - 1) as 0 | 1 | 2}`);
  if (view.projection.status === 'finished' || view.projection.status === 'cancelled')
    return { actions: [], round: phase, hint: '' };
  const active = config.ownerIds[turn % config.ownerIds.length]!;
  const now = Math.max(state.clockAt, Date.now());
  const remaining = Math.ceil(timerRemaining(state, now) / 1000);
  const timed = (kind: number, points?: number) => [
    record(active, { kind, turn, ...timerClock(now), ...(points === undefined ? {} : { points }) }),
  ];
  const panel: Panel = {
    actions: [],
    active,
    seconds: remaining,
    duration: Number(match.rulesSnapshot.definition.durationSeconds),
    round: phase,
    hint: cardsHint(lang, cards, !remaining),
  };
  if (deadline === null) {
    if (remaining > 0)
      panel.actions.push(
        button('startTimer', t(state.started ? 'timesUp.resume' : 'timesUp.start'), [], () =>
          timed(0),
        ),
      );
  } else {
    panel.timer = remaining;
    const pause = button('pauseTimer', t('timesUp.pause'), [], () => timed(1));
    pause.hidden = !remaining;
    panel.actions.push(pause);
  }
  if (state.started)
    panel.actions.push(
      button(
        'score',
        t('timesUp.record'),
        [numeric('points', t('timesUp.points'), 0, cards)],
        (v) => timed(2, Number(v.points)),
      ),
      button('resetTimer', t('timesUp.reset'), [], () => timed(3)),
    );
  return panel;
}

function panel(
  match: MatchRecord,
  view: JournalView,
  lang: Lang,
  checkoutPage = 0,
  pendingOwner?: string,
): Panel {
  const config = parseConfig(matchEngineConfig(match));
  const name = (id: string) =>
    match.teamsSnapshot.find((s) => s.id === id)?.name ??
    match.playersSnapshot.find((p) => p.id === id)?.displayName ??
    id;
  const ctx = { match, view, config, name, t: labels(lang), lang };
  const game = match.rulesSnapshot.gameId;
  if (isScoreSheet(game)) return sheetPanel(ctx, game);
  switch (game) {
    case 'petanque':
      return petanque(ctx);
    case 'molkky':
      return molkky(ctx);
    case 'darts':
      return dartsPanel(ctx, checkoutPage, pendingOwner);
    case 'times-up':
      return timesUp(ctx);
    case '6-qui-prend':
      return penalties(ctx);
    case 'skull-king':
      return skull(ctx);
    case 'flip-7':
      return flip(ctx);
    case '421':
      return four21(ctx);
    case '5000-10000':
      return farkle(ctx);
    case 'yams':
      return yams(ctx);
    default:
      throw new EngineError('invalid_rules');
  }
}

export function controls(
  match: MatchRecord,
  view: JournalView,
  lang: Lang,
  checkoutPage = 0,
  pendingOwner?: string,
): Omit<Panel, 'actions'> & { actions: Action[] } {
  const { actions, ...data } = panel(match, view, lang, checkoutPage, pendingOwner);
  if (view.projection.status !== 'in_progress')
    return { ...data, actions: [], active: undefined, timer: undefined };
  if (match.rulesSnapshot.gameId === 'times-up') {
    // Ask for an explicit count, including zero, without changing direct command defaults.
    const count = actions.find((a) => a.id === 'score')?.fields[0];
    if (count) count.value = '';
  }
  const active = data.active;
  if (active && match.rulesSnapshot.gameId !== 'darts') {
    const player = activeTeamPlayer(match, view.audit, active);
    if (player) {
      data.metadata = {
        ...data.metadata,
        [active]: { ...data.metadata?.[active], member: player.displayName },
      };
      data.details = {
        ...data.details,
        [active]: [player.displayName, data.details?.[active]].filter(Boolean).join(' · '),
      };
    }
  }
  return {
    ...data,
    actions: actions
      .filter((a) => !a.hidden)
      .map(({ id, label, fields }) => ({ id, label, fields })),
  };
}

export function commands(
  match: MatchRecord,
  view: JournalView,
  action: string,
  values: Values,
): JournalAction[] {
  if (view.projection.status !== 'in_progress') throw new EngineError('invalid_command');
  const spec = panel(match, view, 'en').actions.find((a) => a.id === action);
  if (!spec) throw new EngineError('invalid_command');
  // The first available cell is a display default. Only the player can choose where to score.
  if (match.rulesSnapshot.gameId === 'yams' && !Object.hasOwn(values, 'category'))
    throw new EngineError('invalid_command');
  return spec.run(readFields(spec.fields, values));
}
