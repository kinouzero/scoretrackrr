import type { EngineState } from '#lib/domain/engine/types';
import type { MatchRecord } from '#lib/domain/records';
import { skullCounterLimits } from '#lib/application/skull-counters';
import { recorded } from './corrections';
import { type FlipState, flip7Score } from '#lib/domain/games/flip7';
import { createSixNimmtGame, type SixNimmtState } from '#lib/domain/games/six-nimmt';
import {
  createSkullKingGame,
  skullCards,
  skullRequiresAllTricks,
  type SkullCapture,
  type SkullState,
} from '#lib/domain/games/skull-king';
import {
  button,
  nextRound,
  numeric,
  range,
  record,
  roundLabel,
  toggle,
  type Context,
  type Panel,
} from './fields';

// Use the last undone rows as editable defaults, never as committed scores.
function recalledRows({ view }: Context, round: number, field: 'points' | 'bid') {
  const values = new Map<string, number>();
  const targets = new Set<string>();
  for (let i = view.audit.length - 1; i >= 0; i--) {
    const { action } = view.audit[i]!;
    if (action.type === 'pause' || action.type === 'resume') continue;
    if (action.type !== 'undo') break;
    targets.add(action.targetEventId);
  }
  if (targets.size) {
    for (const { event, action } of view.audit) {
      if (!targets.has(event.id)) continue;
      const command = recorded(action);
      if (command?.values.round === round && command.values[field] !== undefined)
        values.set(command.ownerId, command.values[field]);
    }
  }
  return values;
}

export function penalties(ctx: Context): Panel {
  const {
    match,
    config: { ownerIds: ids },
    name,
    view,
    t,
    lang,
  } = ctx;
  const { entries, round } = view.state as SixNimmtState;
  const game = createSixNimmtGame(match.rulesSnapshot.definition);
  const pending = ids
    .map((id, i) => ({ id, key: 'p' + i }))
    .filter(({ id }) => entries[id] === null);
  const recalled = recalledRows(ctx, round, 'points');
  const remaining =
    game.roundLimit(ids.length) - ids.reduce((sum, id) => sum + (entries[id] ?? 0), 0);
  const details = Object.fromEntries(
    ids.map((id) => [id, entries[id] === null ? '' : t('sixNimmt.points') + ' · ' + entries[id]]),
  );
  const options = game.options;
  const hint = [
    t('sixNimmt.points'),
    options.expansion === 'surprises'
      ? t('sixNimmt.surprisesHint')
      : options.expansion === 'jokers'
        ? t('sixNimmt.jokers')
        : '',
    options.passCards ? t('sixNimmt.passCards') : '',
    options.variableRows ? t('sixNimmt.variableRows') : '',
  ]
    .filter(Boolean)
    .join(' · ');
  return {
    round: roundLabel(lang, round),
    details,
    hint,
    actions: [
      pending.length
        ? button(
            'penalties',
            t('sixNimmt.record'),
            pending.map(({ id, key }) => numeric(key, name(id), 0, remaining, recalled.get(id))),
            (v) => pending.map(({ id, key }) => record(id, { round, points: Number(v[key]) })),
          )
        : nextRound(ctx, round),
    ],
  };
}

export function skull(ctx: Context): Panel {
  const {
    match,
    config: { ownerIds: ids },
    name,
    view,
    t,
    lang,
  } = ctx;
  const { entries, round } = view.state as SkullState;
  const game = createSkullKingGame(match.rulesSnapshot.definition);
  const cards = skullCards(round, ids.length, game.options);
  const details = Object.fromEntries(
    ids.map((id) => {
      const row = entries[id]!;
      return [
        id,
        t('skull.bid') + ' ' + (row.bid ?? '–') + ' · ' + t('skull.won') + ' ' + (row.won ?? '–'),
      ];
    }),
  );
  const panel: Panel = {
    actions: [],
    round: roundLabel(lang, round) + (round > 10 ? ' · ' + t('skull.overtime') : ' / 10'),
    details,
    hint: t(ids.length === 2 ? 'skull.duelBids' : 'skull.bidPhase'),
  };
  const pending = ids
    .map((id, i) => ({ id, key: 'p' + i }))
    .filter(({ id }) => entries[id]!.bid === null);
  if (pending.length) {
    const recalled = recalledRows(ctx, round, 'bid');
    panel.actions.push(
      button(
        'bids',
        t('skull.recordBids'),
        pending.map(({ id, key }) => numeric(key, name(id), 0, cards, recalled.get(id))),
        (v) => pending.map(({ id, key }) => record(id, { round, kind: 0, bid: Number(v[key]) })),
      ),
    );
    return panel;
  }
  const remaining = ids.filter((id) => entries[id]!.won === null);
  if (!remaining.length) {
    let hint = t('skull.complete');
    if (ids.length === 2) {
      const count = cards - ids.reduce((sum, id) => sum + entries[id]!.won!, 0);
      if (count > 0) {
        hint = t(
          game.options.advancedCards || game.options.expansion
            ? 'skull.unclaimed'
            : 'skull.ghostTricks',
          { count },
        );
      }
    }
    return { ...panel, hint, actions: [nextRound(ctx, round)] };
  }
  const active = remaining[0]!;
  const limits = skullCounterLimits(entries, {}, active, cards, game.captureCaps);
  const bonusFields = Object.keys(game.captureCaps) as SkullCapture[];
  const required =
    remaining.length === 1 && skullRequiresAllTricks(ids.length, game.options) ? limits.won : 0;
  const fields = [
    numeric('won', t('skull.won'), required, limits.won),
    ...bonusFields
      .filter(
        (field) =>
          limits[field]! > 0 && (limits.won > 0 || field === 'monsters' || field === 'loot'),
      )
      .map((field) => numeric(field, t(`skull.bonusFields.${field}`), 0, limits[field]!)),
  ];
  panel.active = active;
  panel.hint =
    name(active) +
    ' · ' +
    t('skull.bid') +
    ' ' +
    entries[active]!.bid +
    ' · ' +
    t('skull.won') +
    ' ' +
    (required === limits.won ? String(required) : '0–' + limits.won);
  panel.actions.push(
    button('result', t('skull.recordResult'), fields, (v) => [
      record(active, {
        round,
        kind: 1,
        won: Number(v.won),
        ...Object.fromEntries(bonusFields.map((key) => [key, Number(v[key] ?? 0)])),
      }),
    ]),
  );
  return panel;
}

export function flip(ctx: Context): Panel {
  const {
    config: { ownerIds: ids },
    view,
    t,
    lang,
  } = ctx;
  const { hands, round } = view.state as FlipState;
  const active = ids.find((id) => hands[id] === null);
  const details = Object.fromEntries(
    ids.map((id) => {
      const hand = hands[id];
      return [
        id,
        !hand ? t('flip.pending') : hand.bust ? t('flip.recordBust') : '+' + flip7Score(hand),
      ];
    }),
  );
  const panel: Panel = {
    actions: [],
    round: roundLabel(lang, round),
    hint: t('flip.sevenBonus'),
    details,
    active,
  };
  if (!active) return { ...panel, actions: [nextRound(ctx, round)] };
  const numbers = range(13),
    modifiers = range(5);
  const used = Object.values(hands).filter((h) => h !== null);
  const fields = [
    ...numbers
      .filter((i) => used.filter((h) => h.cards & (1 << i)).length < Math.max(1, i))
      .map((i) => toggle('card' + i, t('flip.cards') + ' · ' + i)),
    ...modifiers
      .filter((i) => !used.some((h) => h.modifiers & (1 << i)))
      .map((i) => toggle('mod' + i, '+' + (i + 1) * 2)),
    ...(!used.some((h) => h.double) ? [toggle('double', t('flip.double'))] : []),
  ];
  panel.actions.push(
    button('hand', t('flip.record'), fields, (v) => {
      const mask = (keys: number[], prefix: string) =>
        keys.reduce((bits, i) => bits | (v[prefix + i] === 'true' ? 1 << i : 0), 0);
      return [
        record(active, {
          round,
          cards: mask(numbers, 'card'),
          modifiers: mask(modifiers, 'mod'),
          double: Number(v.double === 'true'),
          bust: 0,
        }),
      ];
    }),
    button('bust', t('flip.recordBust'), [], () => [
      record(active, { round, cards: 0, modifiers: 0, double: 0, bust: 1 }),
    ]),
  );
  return panel;
}

const dealt = new Set([
  'skull-king',
  'flip-7',
  '6-qui-prend',
  'skyjo',
  'cabo',
  'rummy',
  'uno',
  'belote',
  'tarot',
]);
export function dealer(m: MatchRecord, state: EngineState) {
  if (!dealt.has(m.rulesSnapshot.gameId) || m.status === 'finished' || m.status === 'cancelled')
    return;
  const round = 'round' in state ? Number(state.round) : state.eventCount + 1;
  const people = new Map(m.playersSnapshot.map((p) => [p.id, p.displayName]));
  const order: string[] = [];
  if (m.mode === 'teams') {
    const teams = m.teamsSnapshot;
    const size = Math.max(...teams.map((t) => t.playerIds.length));
    for (let i = 0; i < size; i++)
      for (const team of teams) {
        const id = team.playerIds[i];
        if (id) order.push(id);
      }
  } else order.push(...people.keys());
  return people.get(order[(round - 1) % order.length]!);
}
