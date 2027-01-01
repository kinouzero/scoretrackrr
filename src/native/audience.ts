import type { EngineState } from '#lib/domain/engine/types';
import type { FarkleState } from '#lib/domain/games/farkle';
import type { MolkkyState } from '#lib/domain/games/molkky';
import { isScoreSheet, scoreSheetSpec } from '#lib/domain/games/score-sheets';
import type { TimesUpState } from '#lib/domain/games/times-up';
import { yamsTotals } from '#lib/domain/games/yams';
import type { MatchRecord } from '#lib/domain/records';
import type { PracticeSession } from './darts-lab';
import { labels } from './fields';
import type { MatchCard } from './matches';
import type { Lang } from './types';

type Player = MatchCard['players'][number];
type Translator = ReturnType<typeof labels>;
const line = (...parts: (string | undefined)[]) => parts.filter(Boolean).join(' · ');

function dartStats(player: Player, t: Translator, lang: Lang) {
  const { sets, legs, average, visitCount, visits, marks } = player;
  const played = visitCount && !marks;
  return {
    primary: line(
      sets === undefined ? '' : t('dartsBoard.setsWon', { count: sets }),
      legs === undefined ? '' : t('dartsBoard.legsWon', { count: legs }),
      played ? t('audience.average', { value: localNumber(average!, lang) }) : '',
    ),
    secondary: played ? line(t('dartsBoard.recent'), visits!.join(' / ')) : '',
    marks,
  };
}

function localNumber(value: string, lang: Lang) {
  return lang === 'fr' ? value.replace('.', ',') : value;
}

function practiceTarget(session: PracticeSession, t: Translator) {
  if (session.checkout.length) return line(t('dartsBoard.suggested'), session.checkout.join(' → '));
  if (session.target) return line(t('cricket.target'), session.target);
  switch (session.table?.goal) {
    case -2:
      return t('darts.multipliers.1');
    case -3:
      return t('darts.multipliers.2');
    case 0:
      return t(session.mode === 'killer' ? 'practice.rivals' : 'practice.free');
    default:
      return '';
  }
}

// Only names at the current table are public. Keep saved opponents, coaching
// profiles, past visits and hit maps on the scorer's device.
export function practiceAudience(session: PracticeSession, lang: Lang) {
  const { table, mode, game, status, waiting, darts, hits, goal, visits, visitCount } = session;
  const t = labels(lang);
  const active = status === 'active';
  const rival = game === 'x01' || game === 'cricket';
  const opponent = t(mode === 'ghost' ? 'practice.ghost' : 'practice.computer');
  const you = t('practice.you');
  const playing = waiting ? 'waiting' : 'active';
  const recent = line(session.bust ? t('dartsBoard.bust') : '', session.recent.join('   '));
  const dartsPlayed = (count: number) => line(t('dartsBoard.darts'), String(count));
  const accuracy = (successes: number, attempts: number) =>
    attempts ? Math.round((100 * successes) / attempts) + '%' : '';

  function side(cpu: boolean) {
    const marks = cpu ? session.opponentMarks : session.marks;
    const score = cpu ? session.opponent : session.score;
    const progress = mode === 'bobs27' ? visits : hits;
    const won = cpu ? status === 'lost' : status === 'won';
    const closed = marks.filter((mark) => mark === 3).length;
    return {
      id: cpu ? 'cpu' : 'player',
      name: cpu ? opponent : you,
      role: won ? 'winner' : active && !cpu ? playing : 'idle',
      score:
        goal && mode !== 'bobs27'
          ? hits + '/' + goal
          : marks.length && !session.cricketPoints
            ? closed + '/' + marks.length
            : String(score),
      primary: cpu
        ? session.reply.join('   ')
        : rival
          ? recent
          : goal || mode === 'lights'
            ? accuracy(hits, darts)
            : '',
      secondary: '',
      marks: marks.length ? marks : undefined,
      progress: goal ? progress / goal : undefined,
    };
  }

  const players = table
    ? table.players.map((player, index) => {
        const { name, score, attempts, winner, number, armed } = player;
        const targets = mode === 'targets';
        return {
          id: String(index),
          name: name || you,
          role: winner ? 'winner' : active && table.index === index ? playing : 'idle',
          score: targets ? score + '/' + attempts : String(score),
          primary:
            mode === 'killer'
              ? line('D' + number, armed && score ? t('practice.armed') : '')
              : targets
                ? accuracy(score, attempts)
                : dartsPlayed(attempts),
          secondary: '',
          progress: mode === 'clock' ? score / 21 : undefined,
        };
      })
    : rival
      ? [side(false), side(true)]
      : [side(false)];

  function headline() {
    if (active) {
      if (waiting) return t('audience.handoff');
      const current = table?.players[table.index]?.name;
      return current ? t('audience.turn', { name: current }) : t('home.eyebrow');
    }
    if (status === 'expired') return t('practice.expired');
    if (status === 'limit') return t('practice.limit');
    if (status === 'draw') return t('practice.draw');
    if (status === 'lost' && !rival) return t('practice.belowZero');
    if (status === 'won' && !table?.players[0]?.name) return t('practice.won');
    const winners = players.filter((p) => p.role === 'winner');
    return t('audience.finished', {
      count: winners.length,
      names: winners.map((p) => p.name).join(', '),
    });
  }

  return {
    title: t(`practice.${mode}`),
    round: table?.rounds
      ? table.round + '/' + table.rounds
      : visitCount
        ? line(t('dartsStats.visits'), visits + '/' + visitCount)
        : dartsPlayed(darts),
    headline: headline(),
    context: active && !waiting ? practiceTarget(session, t) : '',
    highlight: rival ? '' : recent,
    deadline: active ? session.deadline : undefined,
    players,
  };
}

// Keep this an allowlist. The scorer's full card can contain a secret word, bids,
// photos, editable fields and journal entries that must never appear in the room.
export function audienceScore(card: MatchCard, match: MatchRecord, state: EngineState, lang: Lang) {
  const { gameId, players, round, pendingOwner, lastThrower } = card;
  const finished = card.status === 'finished';
  if (!finished && card.status !== 'in_progress') return;
  const t = labels(lang);
  const active = players.find((player) => player.active);
  const darts = gameId === 'darts' || gameId === 'cricket';
  const sheet = isScoreSheet(gameId) ? scoreSheetSpec(gameId) : undefined;
  const lowWins = sheet?.lowest || gameId === '6-qui-prend';
  const totals = players.map((player) => Number(player.score));
  const best = (lowWins ? Math.min : Math.max)(...totals);
  const tied = totals.every((value) => value === best);
  const target =
    gameId === 'molkky'
      ? 50
      : gameId === 'flip-7'
        ? 200
        : (sheet?.target ??
          Number(match.settingsSnapshot.target ?? match.rulesSnapshot.definition.target));
  const nextLeg = card.actions.some((action) => action.id === 'nextLeg');
  const rules = match.rulesSnapshot.definition;
  const current = active?.member || active?.name;
  let headline = current ? t('audience.turn', { name: current }) : '';
  let context = card.dealer ? t('audience.dealer', { name: card.dealer }) : '';
  let highlight = '';

  if (finished) {
    const winners = players.filter((player) => player.winner);
    headline = t('audience.finished', {
      count: winners.length,
      names: winners.map((player) => player.name).join(', '),
    });
  } else if (pendingOwner) {
    headline = t('audience.handoff');
    context = nextLeg ? card.hint : t('audience.next', { name: current! });
  } else if (nextLeg) {
    headline = card.hint;
  } else if (gameId === 'petanque') {
    headline = t('petanque.nextThrow', { name: active!.name });
  } else if (gameId === 'times-up') {
    highlight = t('timesUp.cards', { n: card.party?.remaining ?? (state as TimesUpState).cards });
    if (card.party) context = t('audience.guessed', { count: card.party.points });
  } else if (gameId === '5000-10000') {
    context = line(t('farkle.diceLeft'), String((state as FarkleState).remaining));
  } else if (gameId === 'skull-king') {
    headline = card.actions.some((action) => action.id === 'bids')
      ? t('audience.bids')
      : current
        ? line(t('audience.tricks'), current)
        : t('skull.complete');
  } else if (lowWins) {
    headline = t('audience.lowest');
  }

  if (darts) {
    const checkout = card.bestCheckout;
    if (checkout) {
      context = line(t('dartsBoard.suggested'), checkout.join(' → '));
    } else if (!lastThrower) {
      const next = players[(players.indexOf(active!) + 1) % players.length]!;
      context = t('audience.next', { name: next.member || next.name });
    }
    highlight = line(
      t('dartsBoard.round', { number: card.visit! }),
      card.dartsThrown.join('   '),
      // The board retains a bust until the next hit, even after the turn has changed.
      pendingOwner && !nextLeg ? card.hint : '',
    );
  } else if (!finished && !context && target > 0) {
    context = t('matchOptions.target', { value: target });
  }

  function score(player: Player) {
    if (player.marks && rules.points === false) {
      const closed = player.marks.filter((mark) => mark === 3).length;
      return closed + '/' + player.marks.length;
    }
    return localNumber(player.score, lang);
  }

  function stats(player: Player) {
    if (darts) return dartStats(player, t, lang);
    if (player.grid) {
      const { upper, bonus } = yamsTotals(player.grid, rules.upperBonus === true);
      const filled = player.grid.filter((cell) => cell !== null).length;
      return {
        primary: t('audience.cells', { count: filled, total: player.grid.length }),
        secondary: line(t('yams.upper'), String(upper), bonus ? '+' + bonus : ''),
        progress: filled / player.grid.length,
      };
    }
    const gap = Math.abs(best - Number(player.score));
    let primary = '';
    let secondary = '';
    if (gameId === 'molkky') {
      const misses = (state as MolkkyState).misses[player.id]!;
      primary = misses === 3 ? t('molkky.out') : t('native.misses', { count: misses });
      if (misses === 3) return { primary, secondary };
    } else if (gameId === '421' || gameId === 'flip-7' || gameId === '6-qui-prend') {
      primary = player.detail.replace(/^🏆\s*/, '');
    }
    if (target > 0 && !lowWins) {
      const left = target - Number(player.score);
      if (!finished && left > 0) secondary = t('audience.left', { count: left });
      return {
        primary,
        secondary,
        progress: Math.max(0, Math.min(1, Number(player.score) / target)),
      };
    }
    if (!tied && gameId !== '421' && !player.winner) {
      secondary = gap
        ? t('audience.behind', { count: localNumber(String(gap), lang) })
        : t('audience.leading');
    }
    return { primary, secondary };
  }

  function role(player: Player) {
    if (player.winner) return 'winner';
    if (pendingOwner || nextLeg) return player.id === lastThrower ? 'waiting' : 'idle';
    return player.active ? 'active' : 'idle';
  }

  return {
    title: card.name,
    round,
    headline,
    context,
    highlight,
    seconds: card.seconds,
    deadline: card.deadline,
    players: players.map((player) => ({
      id: player.id,
      name: player.name,
      memberNames: player.memberNames,
      score: score(player),
      role: role(player),
      ...stats(player),
    })),
  };
}
