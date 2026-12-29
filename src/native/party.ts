import type { TimesUpState } from '#lib/domain/games/times-up';
import type { JournalView } from '#lib/domain/journal';
import type { MatchRecord } from '#lib/domain/records';
import { scoreSlots } from '#lib/domain/score-slots';
import { validateRecord } from '#lib/storage/errors';
import { newId, tables, type Library } from './library';

// Cards are personal notes. Only the timer and confirmed turn totals belong in
// the portable journal, so another device can continue with physical cards.
const key = 'scoretrackrr.party.v1';
interface Deck {
  id: string;
  name: string;
  words: string[];
}
interface Deal extends Deck {
  // A separate permutation per round. Scored cards form a prefix of each order.
  orders: number[][];
  moves: string;
  revision: string;
  history?: { event: string; moves: string; round: number; cards: number }[];
}
interface Collection {
  decks: Deck[];
  deals: Deal[];
}

// The engine creates new arrays on every catalog/order edit. Validate each
// array once even when other games render or a clock ticks repeatedly.
const verifiedCatalogs = new WeakMap<Deck[], Deck[]>();
const verifiedOrders = new WeakMap<number[][], number>();

function collection(lib: Library): Collection {
  const local = lib.preferences[key] as Collection | undefined;
  const raw = local?.decks;
  const deals = Array.isArray(local?.deals) ? local.deals : [];
  if (!Array.isArray(raw)) return { decks: [], deals };
  let decks = verifiedCatalogs.get(raw);
  if (!decks) {
    decks = raw.filter(validDeck);
    verifiedCatalogs.set(raw, decks);
    verifiedCatalogs.set(decks, decks);
  }
  return { decks, deals };
}

function validDeck(deck: Deck) {
  return (
    typeof deck?.id === 'string' &&
    deck.id.length > 0 &&
    typeof deck.name === 'string' &&
    deck.name.length > 0 &&
    deck.name.length <= 60 &&
    Array.isArray(deck.words) &&
    deck.words.length > 0 &&
    deck.words.length <= 1000 &&
    deck.words.every((word) => typeof word === 'string' && word.length > 0 && word.length <= 100)
  );
}

function save(lib: Library, next: Collection) {
  // fork() shares preferences until a write. Never edit a live deck in place.
  lib.preferences = { ...lib.preferences, [key]: next };
}

export function deckCatalog(lib: Library) {
  return collection(lib).decks.map(({ id, name, words }) => ({ id, name, count: words.length }));
}

export function manageDeck(
  lib: Library,
  request: { action: string; id: string; name: string; members: string[] },
) {
  const data = collection(lib);
  if (request.action === 'delete') {
    validateRecord(data.decks.some((d) => d.id === request.id));
    data.decks = data.decks.filter((d) => d.id !== request.id);
    save(lib, data);
    return;
  }
  validateRecord(
    request.action === 'save' &&
      data.decks.length < 64 &&
      typeof request.name === 'string' &&
      Array.isArray(request.members) &&
      request.members.length <= 1000 &&
      request.members.every((word) => typeof word === 'string'),
  );
  const clean = (text: string) => text.normalize('NFC').trim().replace(/\s+/g, ' ');
  const deck = { id: newId(), name: clean(request.name), words: request.members.map(clean) };
  validateRecord(
    validDeck(deck) &&
      !data.decks.some((d) => clean(d.name).toLowerCase() === deck.name.toLowerCase()),
  );
  validateRecord(new Set(deck.words.map((word) => word.toLowerCase())).size === deck.words.length);
  save(lib, { ...data, decks: [...data.decks, deck] });
  return deck.id;
}

function shuffle<T>(input: readonly T[]): T[] {
  const items = [...input];
  for (let i = items.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [items[i], items[j]] = [items[j]!, items[i]!];
  }
  return items;
}

function storeDeal(lib: Library, next: Deal) {
  const { decks, deals } = collection(lib);
  save(lib, { decks, deals: [...deals.filter((deal) => deal?.id !== next.id), next] });
}

export function dealCards(lib: Library, match: MatchRecord, selected?: string, repeat?: string) {
  if (match.rulesSnapshot.gameId !== 'times-up' || (!selected && !repeat)) return;
  const data = collection(lib);
  const deck = selected
    ? data.decks.find((d) => d.id === selected)
    : data.deals.find((d) => d?.id === repeat);
  if (!selected && !deck) return;
  const size = Number(match.rulesSnapshot.definition.cardCount);
  validateRecord(deck !== undefined && validDeck(deck) && deck.words.length >= size);
  const words = shuffle(deck.words).slice(0, size);
  const ids = words.map((_, i) => i);
  storeDeal(lib, {
    id: match.id,
    name: deck.name,
    words,
    orders: [ids, shuffle(ids), shuffle(ids)],
    moves: '',
    revision: newId(),
  });
}

// A cloud replacement can import a different turn under the same match ID.
// Only retain the local draw if the incoming journal has the same head.
function journalHeads(lib: Library, ids: Set<string>) {
  const heads = new Map<string, string>();
  const versions = new Map(tables(lib).matches.map((m) => [m.id, m.version]));
  for (const event of tables(lib).scoreEvents) {
    if (ids.has(event.matchId) && event.sequence === versions.get(event.matchId)) {
      heads.set(event.matchId, event.id);
    }
  }
  return heads;
}

export function pruneDeals(lib: Library, previous?: Library) {
  const { decks, deals } = collection(lib);
  if (!deals.length) return;
  const kept = new Set(
    tables(lib)
      .matches.filter((m) => m.rulesSnapshot.gameId === 'times-up' && m.status !== 'cancelled')
      .map((m) => m.id),
  );
  if (previous) {
    const before = journalHeads(previous, kept);
    const after = journalHeads(lib, kept);
    for (const id of kept) {
      if (!before.has(id) || before.get(id) !== after.get(id)) kept.delete(id);
    }
  }
  save(lib, { decks, deals: deals.filter((d) => d && kept.has(d.id)) });
}

function validMoves(value: string, available: number) {
  if (typeof value !== 'string' || value.length > 10000) return false;
  for (const move of value) {
    if (move === 'g' && available > 0) available--;
    else if (move !== 's' || available < 2) return false;
  }
  return true;
}

function validOrders(orders: number[][], n: number) {
  if (verifiedOrders.get(orders) === n) return true;
  if (
    !Array.isArray(orders) ||
    orders.length !== 3 ||
    !orders.every(
      (order) =>
        Array.isArray(order) &&
        order.length === n &&
        new Set(order).size === n &&
        order.every((i) => Number.isInteger(i) && i >= 0 && i < n),
    )
  )
    return false;
  verifiedOrders.set(orders, n);
  return true;
}

function getDeal(lib: Library, match: MatchRecord, state: TimesUpState): Deal | undefined {
  if (match.rulesSnapshot.gameId !== 'times-up') return;
  const deal = collection(lib).deals.find((row) => row?.id === match.id);
  const n = match.rulesSnapshot.definition.cardCount;
  if (
    !deal ||
    !validDeck(deal) ||
    deal.words.length !== n ||
    typeof deal.revision !== 'string' ||
    !validMoves(deal.moves, state.cards) ||
    !validOrders(deal.orders, deal.words.length)
  )
    return;
  return deal;
}

function applyMoves(order: number[], offset: number, moves: string) {
  const queue = order.slice(offset);
  const guessed: number[] = [];
  let i = 0;
  for (const move of moves) {
    const card = queue[i++]!;
    if (move === 'g') guessed.push(card);
    else queue.push(card);
  }
  return { guessed, remaining: queue.slice(i), prefix: order.slice(0, offset) };
}

function draw(deal: Deal, state: TimesUpState) {
  return applyMoves(deal.orders[state.round - 1]!, deal.words.length - state.cards, deal.moves);
}

// Scoring saves the guessed cards first, followed by the cards still in play.
// Reverse that permutation to recover every pass as well as every correct answer.
function restoreOrder(order: number[], state: TimesUpState, moves: string) {
  const indices = order.map((_, index) => index);
  const parts = applyMoves(indices, order.length - state.cards, moves);
  const original: number[] = [];
  [...parts.prefix, ...parts.guessed, ...parts.remaining].forEach((index, i) => {
    original[index] = order[i]!;
  });
  return original;
}

const ticking = (state: TimesUpState) => state.deadline !== null && state.deadline > Date.now();

export function partyView(lib: Library, match: MatchRecord, view: JournalView) {
  if (match.status !== 'in_progress') return;
  const state = view.state as TimesUpState;
  const deal = getDeal(lib, match, state);
  if (!deal) return;
  const { guessed, remaining } = draw(deal, state);
  return {
    name: deal.name,
    revision: deal.revision,
    points: guessed.length,
    remaining: remaining.length,
    undo: deal.moves.length > 0,
    card: ticking(state) && remaining.length ? deal.words[remaining[0]!] : undefined,
  };
}

export function playCard(
  lib: Library,
  match: MatchRecord,
  view: JournalView,
  action: string,
  revision?: string,
) {
  const state = view.state as TimesUpState;
  const deal = getDeal(lib, match, state);
  validateRecord(
    match.status === 'in_progress' &&
      deal !== undefined &&
      deal.revision === revision &&
      state.started,
  );
  let moves = deal.moves;
  if (action === 'undo') {
    validateRecord(moves.length > 0);
    moves = moves.slice(0, -1);
  } else {
    const { remaining } = draw(deal, state);
    validateRecord(
      ticking(state) &&
        moves.length < 10000 &&
        (action === 'guess' ? remaining.length > 0 : action === 'skip' && remaining.length > 1),
    );
    moves += action === 'guess' ? 'g' : 's';
  }
  storeDeal(lib, { ...deal, moves, revision: newId() });
}

// Find the end of the corrected team's answers in the current round's prefix.
function answerOffset(view: JournalView, event: string, roundStart: number) {
  const slots = scoreSlots(view.audit);
  const target = slots.findIndex(({ revisionId }) => revisionId === event);
  validateRecord(target >= 0);
  let end = -roundStart;
  for (let i = 0; i <= target; i++) {
    const { command } = slots[i]!;
    if (command?.values.kind === 2) end += command.values.points!;
  }
  return end;
}

// Keep the draw aligned with the authoritative journal. A correction can change
// the round, while a timer pause leaves both the order and unsaved guesses intact.
export function reconcileCards(
  lib: Library,
  match: MatchRecord,
  oldView: JournalView,
  newView: JournalView,
  action: string,
  cardRevision?: string,
) {
  const old = oldView.state as TimesUpState;
  const next = newView.state as TimesUpState;
  const deck = getDeal(lib, match, old);
  if (!deck) return;
  const changed = old.turn !== next.turn || old.round !== next.round || old.cards !== next.cards;
  const orders = [...deck.orders];
  let history = Array.isArray(deck.history) ? deck.history : [];
  let moves = '';
  const remember = () => {
    history = [
      ...history,
      {
        event: newView.audit.at(-1)!.event.id,
        round: old.round,
        cards: old.cards,
        moves: deck.moves,
      },
    ];
  };
  if (action === 'score') {
    const { prefix, guessed, remaining } = draw(deck, old);
    validateRecord(deck.revision === cardRevision && next.turn === old.turn + 1);
    const total = (state: TimesUpState) => Object.values(state.totals).reduce((a, b) => a + b, 0);
    validateRecord(total(next) - total(old) === guessed.length);
    orders[old.round - 1] = [...prefix, ...guessed, ...remaining];
    if (deck.moves.includes('s')) remember();
  } else if (action === 'resetTimer') {
    if (deck.moves) remember();
  } else if (action === 'undo') {
    const target = newView.audit[oldView.audit.length]?.action;
    validateRecord(target?.type === 'undo');
    const step = history.find((item) => item?.event === target.targetEventId);
    if (step) history = history.filter((item) => item !== step);
    if (
      step &&
      step.round === next.round &&
      step.cards === next.cards &&
      validMoves(step.moves, next.cards)
    ) {
      moves = step.moves;
      if (next.turn < old.turn)
        orders[next.round - 1] = restoreOrder(orders[next.round - 1]!, next, moves);
    } else if (next.turn < old.turn) {
      moves = 'g'.repeat(next.round === old.round ? next.cards - old.cards : next.cards);
    } else if (next.started || !deck.moves) return;
  } else if (action === 'correct' && changed) {
    // Keep an unfinished turn when an earlier score changes. Take extra
    // points from the back of the pile, never from already guessed cards.
    const target = newView.audit[oldView.audit.length]?.action;
    validateRecord(target?.type === 'correct');
    history = history.filter((step) => step?.event !== target.targetEventId);
    if (old.round !== next.round) validateRecord(!deck.moves);
    else {
      const { prefix, guessed, remaining } = draw(deck, old);
      validateRecord(next.cards >= guessed.length);
      const delta = old.cards - next.cards;
      const offset = answerOffset(
        oldView,
        target.targetEventId,
        (old.round - 1) * deck.words.length,
      );
      const end = offset >= Math.max(0, -delta) ? offset : prefix.length;
      if (delta > 0) prefix.splice(end, 0, ...remaining.splice(-delta));
      if (delta < 0) remaining.push(...prefix.splice(end + delta, -delta));
      let available = next.cards;
      for (const move of deck.moves) {
        if (move === 'g') available--;
        else if (available < 2) continue;
        moves += move;
      }
      orders[next.round - 1] = restoreOrder([...prefix, ...guessed, ...remaining], next, moves);
    }
  } else if (!changed && (next.started || !deck.moves)) return;
  storeDeal(lib, { ...deck, orders, moves, history, revision: newId() });
}
