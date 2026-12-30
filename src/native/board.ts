import { x01CheckoutPage, type CheckoutDart } from '#lib/domain/games/checkouts';
import { cricketTargets, type CricketState } from '#lib/domain/games/cricket';
import type { X01State } from '#lib/domain/games/darts';
import { createDartsMatchGame, type DartsMatchState } from '#lib/domain/games/darts-match';
import { visitAward } from '#lib/domain/games/darts-feedback';
import { dartsScorecard } from '#lib/domain/games/darts-stats';
import { teamPlayerAt } from '#lib/domain/team-turn';
import { audienceCue, impactCue } from '#lib/application/granboard/feedback';
import { button, numeric, range, record, select, toggle, type Context, type Panel } from './fields';

// Both the board and its display use the same immutable journal revision.
const cards = new WeakMap<Context['view'], ReturnType<typeof dartsScorecard>>();

export function scorecard(match: Context['match'], view: Context['view']) {
  let card = cards.get(view);
  if (!card) {
    card = dartsScorecard(match, view.audit);
    cards.set(view, card);
  }
  return card;
}

export function dartAudience(match: Context['match'], view: Context['view']) {
  const { action } = view.audit.at(-1)!;
  if (action.type !== 'record' || action.values.nextLeg) return;
  const visit = scorecard(match, view).completedVisit;
  if (visit?.bust) return 'bust';
  if (visit?.finish) return match.status === 'finished' ? 'win' : 'legWin';
  const { sector, multiplier, total } = action.values;
  // A visit total of 25 or 50 is not evidence that the dart landed in the bull.
  const cue =
    sector === undefined
      ? total === 0
        ? 'miss'
        : 'single'
      : impactCue({ sector, multiplier: multiplier! });
  if (!visit) return cue;
  const cricket = match.rulesSnapshot.definition.engine === 'cricket';
  const award = visitAward(visit.darts, visit.value, cricket ? visit.marks : undefined);
  return audienceCue(cue, award);
}

// Present a feat only on its scoring revision, never after an undo, edit or resume.
export function celebration(match: Context['match'], view: Context['view']) {
  const engine = match.rulesSnapshot.definition.engine;
  const last = view.audit.at(-1);
  if ((engine !== 'x01' && engine !== 'cricket') || last?.action.type !== 'record') return;
  const visit = scorecard(match, view).completedVisit;
  if (!visit || visit.bust || visit.revisionId !== last.event.id) return;
  const award = visitAward(
    visit.darts,
    visit.value,
    engine === 'cricket' ? visit.marks : undefined,
  );
  if (award === 'ton80' || award === 'whiteHorse') return award;
  if (award === 'hatTrick' || award === 'threeInTheBlack') return 'hatTrick';
  if (engine === 'x01' && visit.finish && visit.value >= 100) return String(visit.value);
}

export function dartsPanel(ctx: Context, page = 0, pendingOwner?: string): Panel {
  const { match, view, config, t, name } = ctx;
  const notation = ({ sector, multiplier }: CheckoutDart) => {
    if (sector === 25) return t(multiplier === 2 ? 'darts.shortInnerBull' : 'darts.shortOuterBull');
    const prefix =
      multiplier === 3
        ? t('darts.shortMultipliers.2')
        : multiplier === 2
          ? t('darts.shortMultipliers.1')
          : '';
    return prefix + sector;
  };
  const rules = match.rulesSnapshot.definition;
  const options = match.settingsSnapshot.dartsMatch;
  const matchGame = options === undefined ? undefined : createDartsMatchGame(rules, options);
  const progress = matchGame?.getProgress(view.state, config);
  const order = matchGame?.getLegConfig(view.state, config) ?? config;
  const leg = (matchGame ? (view.state as DartsMatchState).legState : view.state) as
    CricketState | X01State;
  const active = order.ownerIds[leg.turn]!;
  const card = scorecard(match, view);
  // Scoring closes the visit immediately, but the board still shows its thrower until BTN.
  const lastThrower = pendingOwner ?? leg.winnerIds[0];
  const lastSide = lastThrower ? card.sides.get(lastThrower) : undefined;
  const shownDarts = lastSide?.recent.at(-1)?.darts ?? card.darts;
  const details: Record<string, string> = {};
  const metadata: NonNullable<Panel['metadata']> = {};
  const scoreboard: Partial<Panel> = {
    metadata,
    lastThrower,
    dartsThrown: shownDarts.map(notation),
    dartRevisions: shownDarts.map((dart) => dart.revisionId),
    visit: lastSide?.count ?? card.sides.get(active)!.count + 1,
  };
  for (const stats of card.stats) {
    const { id } = stats;
    const side = card.sides.get(id)!;
    const member = teamPlayerAt(match, id, id === lastThrower ? stats.visits - 1 : stats.visits);
    const marks =
      'marks' in leg
        ? cricketTargets
            .map((n, i) => (n === 25 ? t('native.cricketBull') : n) + '×' + leg.marks[id]![i])
            .join(' ')
        : '';
    const visits = side.recent.map((v) => (v.bust ? t('dartsBoard.bust') : v.value)).join(' / ');
    const average = side.count
      ? t('dartsBoard.average') + ' ' + (side.scored / side.count).toFixed(2)
      : '';
    metadata[id] = {
      visitCount: side.count,
      marks: 'marks' in leg ? leg.marks[id] : undefined,
      visits: side.recent.map((v) => (v.bust ? t('dartsBoard.bust') : String(v.value))),
      average: side.count ? (side.scored / side.count).toFixed(2) : '0.00',
      legs: progress?.wins[id],
      sets: progress?.sets?.[id],
      member: member?.displayName,
    };
    details[id] = [
      member?.displayName,
      progress?.sets ? t('dartsBoard.setsWon', { count: progress.sets[id]! }) : '',
      progress ? t('dartsBoard.legsWon', { count: progress.wins[id]! }) : '',
      marks,
      average,
      visits,
    ]
      .filter(Boolean)
      .join(' · ');
  }
  const round = [
    progress?.sets ? t('dartsBoard.set', { number: progress.setNumber }) : '',
    progress ? t('dartsBoard.leg', { number: progress.number }) : '',
    leg.status === 'in_progress' && !pendingOwner
      ? t('dartsBoard.darts') + ' ' + (leg.dartsUsed + 1) + '/3'
      : '',
  ]
    .filter(Boolean)
    .join(' · ');
  if (leg.status === 'finished') {
    const next = progress?.nextStarterId;
    const nextLabel = progress?.setWinnerId
      ? t('dartsMatch.nextSet', { set: progress.setNumber + 1 })
      : t('dartsMatch.nextLeg', { leg: (progress?.number ?? 0) + 1 });
    return {
      ...scoreboard,
      round,
      details,
      active: next,
      hint: next ? nextLabel + ' · ' + name(next) : '',
      actions: next ? [button('nextLeg', nextLabel, [], () => [record(next, { nextLeg: 1 })])] : [],
    };
  }
  if (pendingOwner) {
    return {
      ...scoreboard,
      round,
      details,
      active,
      hint: 'bust' in leg && leg.bust ? t('dartsBoard.bust') : '',
      actions: [button('handoff', t('granboard.nextPlayer'), [], () => [])],
    };
  }
  const dart = button(
    'dart',
    t('darts.record'),
    [
      select(
        'sector',
        t('darts.sector'),
        [
          ...range(20, 1).map((n) => [n, String(n)] as const),
          [25, t('darts.bull')],
          [0, t('darts.miss')],
        ],
        20,
      ),
      select(
        'multiplier',
        t('darts.multiplier'),
        ([0, 1, 2] as const).map((i) => [i + 1, t(`darts.multipliers.${i}`)]),
      ),
    ],
    (v) => [record(active, { sector: Number(v.sector), multiplier: Number(v.multiplier) })],
  );
  const actions = [dart];
  // Throws and checkout routes have dedicated slots. Reserve the hint for live events.
  let hint = '';
  if (!('marks' in leg)) {
    if (leg.bust) hint = t('dartsBoard.bust');
    const doubleOut = rules.doubleOut === true;
    const remaining = leg.totals[active]!;
    if (match.settingsSnapshot.dartsEntry === 'visit') {
      dart.hidden = true;
      const fields = [numeric('total', t('darts.perVisit'), 0, 60 * (3 - leg.dartsUsed))];
      if (doubleOut && remaining <= 60 * (3 - leg.dartsUsed))
        fields.push(toggle('checkout', t('darts.doubleFinish')));
      actions.push(
        button('visit', t('darts.recordVisit'), fields, (v) => [
          record(active, { total: Number(v.total), checkout: Number(v.checkout === 'true') }),
        ]),
      );
    }
    const size = 6;
    const offset =
      Number.isSafeInteger(page) && page >= 0 && Number.isSafeInteger(page * size)
        ? page * size
        : 0;
    const lookup = (start: number) =>
      x01CheckoutPage(remaining, 3 - leg.dartsUsed, doubleOut, start, size);
    let result = lookup(offset);
    if (offset && !result.routes.length) result = lookup(0);
    scoreboard.checkoutPage = offset && offset < result.total ? page : 0;
    scoreboard.checkoutTotal = result.total;
    scoreboard.checkouts = result.routes.map((route) => route.map(notation));
    // Browsing another page must not change the recommendation for the current throw.
    scoreboard.bestCheckout = scoreboard.checkoutPage
      ? lookup(0).routes[0]?.map(notation)
      : scoreboard.checkouts[0];
  }
  return { ...scoreboard, actions, active, hint, round, details };
}
