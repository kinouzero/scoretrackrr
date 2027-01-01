import { describe, expect, it, vi } from 'vitest';
import { translate } from '#lib/i18n/index';
import { gameCatalog } from '#lib/domain/games/catalog';
import { replayJournal, type JournalAction } from '#lib/domain/journal';
import type { JsonObject, MatchRecord, ScoreEventRecord } from '#lib/domain/records';
import { gameOptions, setup, controls, commands } from '../../src/native/games';
import { dealer } from '../../src/native/cards';
import type { Values, Lang } from '../../src/native/types';

const at = '2026-12-01T10:00:00.000Z';
function start(id: string, options: Values = {}, count?: number, asTeams?: boolean) {
  const spec = gameOptions(id, 'en');
  const teams = asTeams ?? spec.teams === 'only';
  const owners = Array.from({ length: count ?? spec.min }, (_, i) => 's' + i);
  const { version, settings } = setup(id, teams, owners, options, at);
  const teamRows = teams
    ? owners.map((id) => ({ id, name: id, playerIds: [id + 'a', id + 'b'], color: '#123456' }))
    : [];
  const players = teams ? teamRows.flatMap((row) => row.playerIds) : owners;
  const match: MatchRecord = {
    id: 'test',
    gameVersionId: version.id,
    organizerPlayerId: players[0]!,
    mode: teams ? 'teams' : 'individual',
    rulesSnapshot: version,
    settingsSnapshot: settings,
    status: 'draft',
    version: 0,
    playersSnapshot: players.map((id) => ({
      id,
      displayName: id,
      color: '#123456',
    })),
    teamsSnapshot: teamRows,
    createdAt: at,
    updatedAt: at,
  };
  let events: ScoreEventRecord[] = [];
  let view = replayJournal(match, events);
  const append = (actions: JournalAction[]) => {
    const incoming = actions.map((action, i) => {
      const sequence = events.length + i + 1;
      return {
        id: 'event' + sequence,
        commandId: 'command' + sequence,
        sequence,
        timestamp: at,
        actorPlayerId: players[0]!,
        deviceId: 'device',
        matchId: match.id,
        payload: { journalVersion: 1, action } as JsonObject,
      };
    });
    const updated = [...events, ...incoming];
    view = replayJournal({ ...match, version: updated.length }, updated);
    events = updated;
  };
  append([{ type: 'start' }]);
  const panel = (lang: Lang = 'en') => controls(match, view, lang);
  const play = (action: string, values: Values = {}) => {
    append(commands(match, view, action, values));
    return panel();
  };
  return { panel, play, state: () => view.state, match, view: () => view };
}

describe('native scoring forms', () => {
  it.each(gameCatalog)('renders localized options and valid action defaults for $id', ({ id }) => {
    const game = start(id);
    for (const lang of ['en', 'fr'] as const) {
      const spec = gameOptions(id, lang);
      const panel = game.panel(lang);
      expect(spec.rules.length).toBeGreaterThan(10);
      expect(panel.actions.length).toBeGreaterThan(0);
      const text = [
        spec.rules,
        panel.round,
        panel.hint,
        ...Object.values(panel.details ?? {}),
        ...panel.actions.map((action) => action.label),
      ];
      for (const field of [...spec.options, ...panel.actions.flatMap((a) => a.fields)]) {
        text.push(field.label, ...(field.choices ?? []).map((choice) => choice.name));
        if (field.type === 'select')
          expect(field.choices?.some((c) => c.id === field.value)).toBe(true);
      }
      expect(text.join(' ')).not.toMatch(/[{}]|NaN|undefined/);
    }
    const action = game.panel().actions[0]!;
    const required: Record<string, Values> = {
      '5000-10000': { keep0: 'true' },
      yams: { category: '0' },
    };
    game.play(action.id, required[id]);
    expect(game.state().eventCount).toBeGreaterThan(0);
  });

  it('uses the requested language for card counts nested in a timer journal entry', () => {
    const entry = (lang: Lang, points: number) =>
      translate('timesUp.entry', { name: 'Blue', kind: 2, points }, lang);
    expect(entry('fr', 1)).toBe('Blue : 1 carte trouvée');
    expect(entry('en', 1)).toBe('Blue: 1 card guessed');
    expect(entry('fr', 0)).toBe('Blue : 0 cartes trouvées');
    expect(entry('en', 2)).toBe('Blue: 2 cards guessed');
  });

  it('uses the scoring side for a dead jack and keeps the previous thrower after a void end', () => {
    const game = start('petanque', { target: '11', boulesPerPlayer: '2' });
    expect(game.play('dead', { p1: '2' }).active).toBe('s1');
    expect(game.play('void').active).toBe('s1');
    expect(() => game.play('points', { points: '3' })).toThrow();
    expect(game.state().totals).toEqual({ s0: 0, s1: 2 });
  });
  it('rotates team members in Mölkky and eliminates after three consecutive misses', () => {
    const game = start('molkky', {}, 2, true);
    for (let i = 0; i < 2; ++i) {
      game.play('score', { points: '0' });
      game.play('score', { points: '4' });
      if (!i) expect(game.panel().metadata?.s0?.member).toBe('s0b');
    }
    expect(game.play('score').actions).toEqual([]);
    expect(game.state().winnerIds).toEqual(['s1']);
  });

  it('keeps X01 checkout suggestions and restores the visit after a double-out bust', () => {
    const game = start('darts', { start: '101', doubleOut: 'true' });
    game.play('dart', { sector: '20', multiplier: '3' });
    const panel = game.panel();
    expect(panel.checkouts).toContainEqual(['T13', 'D1']);
    expect(panel.dartsThrown).toEqual(['T20']);
    expect(panel.hint).toBe('');
    const bust = game.play('dart', { sector: '20', multiplier: '2' });
    expect(bust.active).toBe('s1');
    expect(bust.hint).toBe(translate('dartsBoard.bust', {}, 'en'));
    expect(game.state().totals.s0).toBe(101);
    expect(() => game.play('dart', { sector: '25', multiplier: '3' })).toThrow();
  });
  it.each(['darts', 'cricket'])('exposes the actual winning leg limit for sets in %s', (id) => {
    const { maxLegsPerSet } = gameOptions(id, 'en');
    expect(maxLegsPerSet).toBeGreaterThan(1);
    expect(() => start(id, { legs: 'bestOf' + maxLegsPerSet, sets: '2' })).not.toThrow();
    expect(() => start(id, { legs: String(maxLegsPerSet! + 1), sets: '2' })).toThrow();
    expect(() => start(id, { legs: '1', sets: '2' })).toThrow();
    expect(() => start(id, { legs: String(maxLegsPerSet! + 1) })).not.toThrow();
  });

  it('starts with the cork winner and gives the next leg to the loser in visit mode', () => {
    const game = start('darts', {
      start: '101',
      legs: 'bestOf2',
      sets: '2',
      startingRule: 'loser',
      entry: 'visit',
      cork: '2',
    });
    expect(game.panel().active).toBe('s1');
    expect(game.play('visit', { total: '101' }).actions.map((a) => a.id)).toEqual(['nextLeg']);
    expect(game.play('nextLeg').active).toBe('s0');
    expect(game.panel().details?.s1).toContain('1 leg');
    expect(() => start('cricket', { legs: '2' }, 3)).toThrow();
  });
  it('closes Cricket targets and advances after three darts, with and without points', () => {
    for (const cricketPoints of ['true', 'false']) {
      const game = start('cricket', { cricketPoints });
      game.play('dart', { sector: '20', multiplier: '3' });
      game.play('dart', { sector: '20', multiplier: '1' });
      expect(game.state().totals.s0).toBe(cricketPoints === 'true' ? 20 : 0);
      expect(game.play('dart', { sector: '0' }).active).toBe('s1');
    }
  });

  it('records all bullheads together and rejects a combined total over the deck limit', () => {
    const game = start('6-qui-prend', { expansion: 'surprises' });
    expect(() => game.play('penalties', { p0: '100', p1: '100' })).toThrow();
    expect(game.play('penalties', { p0: '1', p1: '40' }).actions[0]?.id).toBe('nextRound');
    game.play('nextRound');
    game.play('penalties', { p0: '0', p1: '0' });
    expect(game.state().winnerIds).toEqual(['s0']);
    expect(() => start('6-qui-prend', { expansion: 'surprises' }, 9)).toThrow();
  });

  it('scores two human hands and leaves unclaimed tricks to Graybeard', () => {
    expect(gameOptions('skull-king', 'fr')).toMatchObject({ min: 2, max: 8 });
    expect(() => start('skull-king', {}, 1)).toThrow('invalid_config');
    const game = start('skull-king', { loot: 'true' }, 2);
    expect(game.panel().actions[0]?.fields.map((field) => field.id)).toEqual(['p0', 'p1']);
    for (let round = 1; round <= 10; round++) {
      const results = game.play('bids', { p0: '0', p1: '1' });
      expect(results.actions[0]?.fields.some((field) => field.id === 'loot')).toBe(false);
      const second = game.play('result', { won: '0' });
      expect(second.actions[0]?.fields[0]).toMatchObject({ min: 0, max: round });
      game.play('result', { won: '0' });
      if (round < 10) game.play('nextRound');
    }
    expect(game.state()).toMatchObject({ status: 'finished', winnerIds: ['s0'] });
    expect(game.state().totals).toEqual({ s0: 550, s1: -100 });
  });

  it('keeps discarded tricks separate from the ghost with advanced two-player rules', () => {
    const game = start('skull-king', { advancedCards: 'true', rascal: 'true' }, 2);
    game.play('bids', { p0: '1', p1: '0' });
    game.play('result');
    const complete = game.play('result');
    expect(complete.hint).not.toContain('Graybeard');
    expect(game.state().totals).toEqual({ s0: 5, s1: 10 });
  });

  it('records simultaneous bids, limits shared captures and enters the next Skull King round', () => {
    const game = start('skull-king', { expansion: 'true', loot: 'true', rascal: 'true' }, 3);
    const panel = game.play('bids', { p0: '1', p1: '0', p2: '0' });
    expect(panel.actions[0]?.fields.find((f) => f.id === 'loot')?.max).toBe(2);
    game.play('result', { won: '1', b14: '1' });
    expect(game.panel().actions[0]?.fields.map((f) => f.id)).not.toContain('b14');
    game.play('result');
    game.play('result');
    expect(game.play('nextRound').actions[0]?.id).toBe('bids');
    expect(game.state().totals.s0).toBe(30);
  });
  it('scores an empty bust and a seven-card hand, rejecting eight distinct cards', () => {
    const game = start('flip-7');
    game.play('bust');
    const hand = Object.fromEntries(Array.from({ length: 7 }, (_, i) => ['card' + i, 'true']));
    expect(() => game.play('hand', { ...hand, card7: 'true' })).toThrow();
    game.play('hand', hand);
    game.play('bust');
    expect(game.state().totals).toEqual({ s0: 0, s1: 36, s2: 0 });
    expect(game.play('nextRound').active).toBe('s0');
  });
  it('pauses and resumes the timer and rotates the describing player per team', () => {
    vi.useFakeTimers();
    try {
      const game = start('times-up', { durationSeconds: '12', cardCount: '3' });
      expect(game.play('startTimer').timer).toBe(12);
      vi.advanceTimersByTime(4500);
      expect(game.play('pauseTimer').timer).toBeUndefined();
      vi.advanceTimersByTime(9000);
      expect(game.play('startTimer').timer).toBe(8);
      expect(game.play('score', { points: '2' }).active).toBe('s1');
      game.play('startTimer');
      expect(game.play('score', { points: '1' }).metadata?.s0?.member).toBe('s0b');
    } finally {
      vi.useRealTimers();
    }
  });
  it('banks a scoring die, then passes to the next player on a losing roll', () => {
    const game = start('5000-10000');
    game.play('roll', { keep0: 'true' });
    expect(game.play('bank').active).toBe('s1');
    expect(game.state().totals.s0).toBe(100);
    expect(game.play('roll', { d1: '2', d2: '2', d3: '3', d4: '3', d5: '4', d6: '6' }).active).toBe(
      's0',
    );
  });
  it('breaks 421 ties using only eligible sides', () => {
    const game = start('421');
    game.play('roll');
    expect(game.play('roll').actions[0]?.id).toBe('resolve');
    expect(game.play('resolve').actions[0]?.id).toBe('roll');
    expect(game.state().totals.s1).toBe(7);
  });
  it('offers the active player only the scores of open Yams cells, including custom straights', () => {
    const game = start(
      'yams',
      { fixedFourKind: 'true', smallStraight: '27', largeStraight: '1000' },
      2,
    );
    const points = () =>
      game
        .panel()
        .actions.find((a) => a.id === 'score')!
        .fields.find((f) => f.id === 'points')!;
    expect(points().value).toBe('');
    const scores = points().scoresByCategory!;
    expect(Object.keys(scores)).toHaveLength(13);
    for (let face = 1; face <= 6; face++)
      expect(scores[face - 1]).toEqual([0, face, 2 * face, 3 * face, 4 * face, 5 * face]);
    expect(scores).toMatchObject({
      7: [0, 40],
      8: [0, 25],
      9: [0, 27],
      10: [0, 1000],
      11: [0, 50],
    });
    expect(() => game.play('score', { category: '3' })).toThrow('invalid_command');
    expect(() => game.play('score', { category: '3', points: '7' })).toThrow('invalid_command');
    game.play('score', { category: '3', points: '12' });
    expect(points().scoresByCategory![3]).toEqual(scores[3]);
    game.play('score', { category: '10', points: '1000' });
    expect(points().scoresByCategory![3]).toBeUndefined();
    expect(game.state().totals).toEqual({ s0: 12, s1: 1000 });
  });

  it('allows a scratch or five-dice totals for three of a kind, sum-based four of a kind and chance', () => {
    const game = start('yams');
    const fields = game.panel().actions.find((a) => a.id === 'score')!.fields;
    const scores = fields.find((f) => f.id === 'points')!.scoresByCategory!;
    for (const id of [6, 7, 12])
      expect(scores[id]).toEqual([0, ...Array.from({ length: 26 }, (_, n) => n + 5)]);
    for (const points of ['1', '4', '31', '5.5'])
      expect(() => game.play('score', { category: '12', points })).toThrow('invalid_command');
    game.play('score', { category: '6', points: '0' });
    game.play('score', { category: '7', points: '5' });
    game.play('score', { category: '12', points: '30' });
    expect(game.state().totals.s0).toBe(35);
  });

  it('requires an explicit Yams cell before scoring a roll or scratching a cell', () => {
    const game = start('yams');
    const sixes = { d1: '6', d2: '6', d3: '6', d4: '6', d5: '6' };
    expect(() => game.play('score', { points: '0' })).toThrow('invalid_command');
    expect(() => game.play('dice', sixes)).toThrow('invalid_command');
    game.play('dice', { category: '5', ...sixes });
    expect(game.state().totals.s0).toBe(30);
  });

  it('locks filled Yams categories, rotates and uses the configured four of a kind score', () => {
    const game = start('yams', { fixedFourKind: 'true' }, 2);
    expect(game.play('dice', { category: '7', d5: '5' }).active).toBe('s1');
    game.play('score', { category: '1', points: '4' });
    expect(() => game.play('score', { category: '7', points: '0' })).toThrow();
    expect(game.state().totals).toEqual({ s0: 40, s1: 4 });
  });

  it('automatically advances Scrabble turns and awards leftover points to the player who went out', () => {
    const game = start('scrabble');
    expect(game.play('score', { points: '12' }).active).toBe('s1');
    game.play('score', { points: '20' });
    game.play('finish', { p0: '5' });
    expect(game.state().totals).toEqual({ s0: 7, s1: 25 });
  });
  it('supports Tarot half points and a distinct partner in a five-player hand', () => {
    const game = start('tarot', {}, 5);
    expect(() => game.play('score', { partner: '0' })).toThrow();
    game.play('score', { cardPoints: '56', half: 'true', partner: '1' });
    expect(game.state().totals).toEqual({ s0: 51, s1: 25.5, s2: -25.5, s3: -25.5, s4: -25.5 });
  });
  it.each([
    ['skyjo', { p0: '15', p1: '10' }, 30],
    ['uno', { numbers: '3', actions: '1', wilds: '2', drawColor: '1' }, 183],
    ['qwixx', { p0_blue: '3', p0_penalties: '1' }, 1],
    ['seven-wonders', { p0_gear: '1', p0_tablet: '1', p0_compass: '1', p0_coins: '7' }, 12],
    [
      'clever',
      {
        p0_yellow: '1',
        p0_green: '2',
        p0_orange: '3',
        p0_purple: '4',
        p0_blue: '5',
        p0_foxes: '2',
      },
      17,
    ],
    ['dominoes', { p1: '6' }, 6],
    ['rummy', { p1: '14' }, 14],
    ['belote', { p0: '60', p1: '102' }, 60],
  ] as [string, Values, number][])(
    'computes %s before committing the scores',
    (id, values, expected) => {
      const game = start(id);
      game.play('score', values);
      expect(game.state().totals.s0).toBe(expected);
    },
  );
});

describe('late rounds and variant rules', () => {
  it('exposes all enabled Take 6 rules and falls back to the side ID in a partial roster', () => {
    const game = start('6-qui-prend', {
      expansion: 'jokers',
      passCards: 'true',
      variableRows: 'true',
    });
    const panel = controls({ ...game.match, playersSnapshot: [] }, game.view(), 'en');
    expect(panel.actions[0]?.fields[0]?.label).toBe('s0');
    for (const key of ['sixNimmt.jokers', 'sixNimmt.passCards', 'sixNimmt.variableRows'] as const)
      expect(panel.hint).toContain(translate(key, {}, 'en'));
  });

  it('keeps dealer order across teams that have different sizes', () => {
    const { match, state } = start('belote');
    const [a, b] = match.teamsSnapshot;
    const mixed = { ...match, teamsSnapshot: [{ ...a!, playerIds: a!.playerIds.slice(0, 1) }, b!] };
    const current = state();
    const rounds = [1, 2, 3, 4].map((round) => ({ ...current, round }));
    expect(rounds.map((state) => dealer(mixed, state))).toEqual(['s0a', 's1a', 's1b', 's0a']);
  });

  it('continues a tied ten-round match in overtime', () => {
    const game = start('skull-king', {}, 2);
    for (let round = 1; round <= 10; round++) {
      game.play('bids', { p0: '0', p1: '0' });
      game.play('result');
      game.play('result');
      game.play('nextRound');
    }
    expect(game.panel().round).toContain(translate('skull.overtime', {}, 'en'));
    expect(game.state().totals).toEqual({ s0: 550, s1: 550 });
  });

  it('requires the last player to claim the remaining trick when there is no ghost', () => {
    const game = start('skull-king', {}, 3);
    game.play('bids', { p0: '0', p1: '0', p2: '1' });
    game.play('result');
    const last = game.play('result');
    expect(last.actions[0]?.fields[0]).toMatchObject({ id: 'won', min: 1, max: 1 });
    expect(() => game.play('result', { won: '0' })).toThrow('invalid_command');
  });

  it('limits discharge throws to the number used by the first player in 421', () => {
    const game = start('421');
    for (let round = 0; round < 3; round++) {
      game.play('roll');
      game.play('roll');
      game.play('resolve', { best: String(round % 2), worst: String(1 - (round % 2)) });
    }
    const throws = () =>
      game
        .panel()
        .actions[0]?.fields.find((f) => f.id === 'throws')
        ?.choices?.map((c) => c.id);
    expect(throws()).toEqual(['1', '2', '3']);
    game.play('roll', { throws: '2' });
    expect(throws()).toEqual(['1', '2']);
    expect(() => game.play('roll', { throws: '3' })).toThrow('invalid_command');
  });

  it.each([true, false])('displays the Yams upper bonus only when enabled (%s)', (enabled) => {
    const game = start('yams', { upperBonus: String(enabled) }, 2);
    for (let category = 0; category < 6; category++) {
      const input = { category: String(category), points: String((category + 1) * 3) };
      game.play('score', input);
      game.play('score', input);
    }
    expect(game.panel().details!.s0!.includes('+35')).toBe(enabled);
    expect(game.state().totals.s0).toBe(enabled ? 98 : 63);
  });

  it('enforces a matching upper cell before using the Yams joker elsewhere', () => {
    const game = start('yams', { joker: 'true' }, 2);
    game.play('dice', { category: '11' });
    game.play('dice', { category: '1' });
    expect(() => game.play('dice', { category: '8' })).toThrow('invalid_command');
    expect(game.play('dice', { category: '0' }).active).toBe('s1');
  });
});
