import { expect, it } from 'vitest';
import { nativeClient, openSession } from '../fixtures/native';

it('compares visible records without returning private fields or changing either session', () => {
  const source = openSession('fr');
  const members = ['Ada', 'Zoé'].map(
    (name) => source('player', { name, email: name + '@example.org' }).savedId,
  );
  const removed = source('player', { name: 'Removed' });
  source('deletePlayer', { id: removed.savedId });
  source('team', { name: 'Private', members });
  source('favorite', { id: 'petanque' });
  const { match } = source('create', { gameId: 'petanque', members }).view;
  const [last] = source('pause', { id: match.id }).view.matches;
  const data = source('snapshot').export;
  const summary = {
    ok: true,
    overview: {
      players: 2,
      teams: 1,
      matches: 1,
      favorites: 1,
      latest: { name: 'Pétanque', updatedAt: last.updatedAt },
    },
  };
  expect(source('inspect')).toEqual(summary);
  const target = nativeClient('fr');
  expect(target('inspect', { data })).toEqual(summary);
  target('snapshot', {}, false);
  target('init');
  const before = target('snapshot');
  const old = JSON.stringify({ version: 2, backup: data, presets: [] });
  expect(target('inspect', { data: old })).toEqual(summary);
  expect(target('snapshot')).toEqual(before);
  expect(source('snapshot').export).toEqual(data);
  expect(target('inspect').overview).toEqual({ players: 0, teams: 0, matches: 0, favorites: 0 });
});

it('applies the same validation to a preview and a replacement, including empty legacy copies', () => {
  const call = nativeClient('fr');
  const local = call('init').state;
  const before = call('snapshot');
  const old = { version: 2, backup: before.export, presets: [] };
  for (const data of [null, '', '{', local, JSON.stringify(old)]) {
    call('inspect', { data }, false);
    call('replace', { data }, false);
  }
  expect(call('snapshot')).toEqual(before);
  expect(
    call('inspect', { data: JSON.stringify({ ...old, cleared: true }) }).overview.matches,
  ).toBe(0);
});
