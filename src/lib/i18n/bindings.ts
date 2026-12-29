// Typed message bindings. Translatable text lives only in locales/*.json.
import type { MessageValues, Translator } from './catalog';
function localizeTree<T extends object>(tree: T, translate: Translator): T {
  const cache = new Map<PropertyKey, unknown>();
  return new Proxy(tree, {
    get(target, key, receiver) {
      const value = Reflect.get(target, key, receiver);
      if (typeof value === 'string') return translate(value);
      if (value && typeof value === 'object') {
        if (!cache.has(key)) cache.set(key, localizeTree(value, translate));
        return cache.get(key);
      }
      return value;
    },
  });
}
export function bindMessages(resolve: Translator) {
  const translate = (key: string, values: Record<string, unknown> = {}) =>
    resolve(
      key,
      Object.fromEntries(
        Object.entries(values).map(([name, value]) => [name, value ?? '']),
      ) as MessageValues,
    );
  return localizeTree(
    {
      sharing: {
        transferEntry: (name: string) => translate('sharing.transferEntry', { name }),
      },
      flip: {
        entry: (name: string, round: number, points: number, bust = 0) =>
          translate('flip.entry', { name, round, points, bust }),
      },
      skull: {
        entry: (name: string, round: number, kind: number, value: number) =>
          translate('skull.entry', { name, round, kind, value }),
        nextEntry: (round: number) => translate('skull.nextEntry', { round, nextRound: round + 1 }),
      },
      dartsMatch: {
        nextEntry: (name: string) => translate('dartsMatch.nextEntry', { name }),
      },
      darts: {
        visitEntry: (name: string, total: number, checkout: number) =>
          translate('darts.visitEntry', {
            name,
            total,
            checkout,
            hasCheckout: checkout ? 'yes' : 'no',
          }),
        entry: (name: string, sector: number, multiplier: number) =>
          translate('darts.entry', { name, sector, multiplier, points: sector * multiplier }),
      },
      farkle: {
        entry: (name: string, kind: number, dice: string, kept = '', points = 0) =>
          translate('farkle.entry', { name, kind, dice, kept, points }),
      },
      sixNimmt: {
        entry: (name: string, round: number, points: number) =>
          translate('sixNimmt.entry', { name, round, points }),
        nextEntry: (round: number) => translate('sixNimmt.nextEntry', { round }),
      },
      timesUp: {
        cards: (n: number) => translate('timesUp.cards', { n }),
        entry: (name: string, kind: number, points?: number) =>
          translate('timesUp.entry', { name, kind, points }),
      },
      molkky: {
        entry: (name: string, points: number) => translate('molkky.entry', { name, points }),
      },
      four21: {
        entry: (name: string, dice: string, throws: number) =>
          translate('four21.entry', { name, dice, throws }),
        tiebreak: (best: string, worst: string) => translate('four21.tiebreak', { best, worst }),
      },
      nav: {
        home: 'nav.home',
        settings: 'nav.settings',
      },
      players: {
        edit: (name: string) => translate('players.edit', { name }),
        selectedCount: (count: number) => translate('players.selectedCount', { count }),
        error: 'players.error',
        conflict: 'players.conflict',
        invalidName: 'players.invalidName',
        invalidEmail: 'players.invalidEmail',
        invalidAppearance: 'players.invalidAppearance',
      },
      teams: {
        invalidName: 'teams.invalidName',
        invalidAppearance: 'teams.invalidAppearance',
        invalidMembers: 'teams.invalidMembers',
        invalidDistribution: 'teams.invalidDistribution',
        error: 'teams.error',
        conflict: 'teams.conflict',
      },
      matches: {
        error: 'matches.error',
        invalid: 'matches.invalid',
        missing: 'matches.missing',
        record: (name: string, values: string) => translate('matches.record', { name, values }),
        finish: 'matches.finish',
        start: 'matches.start',
        pause: 'matches.pause',
        resume: 'matches.resume',
        cancel: 'matches.cancel',
        correct: (sequence: number, score: string) =>
          translate('matches.correct', { sequence, score }),
        undo: (sequence: number) => translate('matches.undo', { sequence }),
      },
      petanque: {
        invalidSetup: 'petanque.invalidSetup',
        invalidEnd: 'petanque.invalidEnd',
        conflict: 'petanque.conflict',
        error: 'petanque.error',
        invalidCorrection: 'petanque.invalidCorrection',
        limit: 'petanque.limit',
        voidLabel: 'petanque.voidLabel',
        scoreLabel: (name: string, points: number) =>
          translate('petanque.scoreLabel', { name, points }),
        deadLabel: (result: string, first: number, second: number) =>
          translate('petanque.deadLabel', { result, first, second }),
      },
      settings: {
        quota: 'settings.quota',
      },
      yams: {
        categories: [
          'yams.categories.0',
          'yams.categories.1',
          'yams.categories.2',
          'yams.categories.3',
          'yams.categories.4',
          'yams.categories.5',
          'yams.categories.6',
          'yams.categories.7',
          'yams.categories.8',
          'yams.categories.9',
          'yams.categories.10',
          'yams.categories.11',
          'yams.categories.12',
        ],
        cell: (owner: string, category: string, score: number | null) =>
          translate('yams.cell', {
            owner,
            category,
            score,
            hasScore: score === null ? 'no' : 'yes',
          }),
        entry: (owner: string, category: string, points: number) =>
          translate('yams.entry', { owner, category, points }),
      },
    },
    translate,
  );
}
