import { expect, it } from 'vitest';
import { statePatch } from '../../src/native/state-patch';
import { addPlayers, nativeClient } from '../fixtures/native';

function restore(previous: string, patch: NonNullable<ReturnType<typeof statePatch>>) {
  const saved =
    patch.spans.map(({ text, start, end }) => text + previous.slice(start, end)).join('') +
    patch.tail;
  expect(saved.length).toBe(patch.length);
  return saved;
}

it('keeps Unicode and repeated sections intact and falls back on unrelated or small saves', () => {
  const text = 'a'.repeat(1023) + '🎯' + 'ÀB'.repeat(4200);
  const updated = text + '⚡' + text;
  const delta = statePatch(text.repeat(2), updated)!;
  expect(restore(text.repeat(2), delta)).toBe(updated);
  expect(delta.spans[0]!.end).toBeGreaterThan(1024);
  expect(statePatch(text, 'small')).toBeUndefined();
  expect(statePatch(text, '新'.repeat(10000))).toBeUndefined();
});

it('reuses an unchanged suffix even when a large edit exceeds the forward search budget', () => {
  const end = '🎯' + 'x'.repeat(1023) + 'z'.repeat(16 * 1024);
  const old = 'before' + end;
  const next = 'a'.repeat(12 * 1024) + end;
  const patch = statePatch(old, next)!;
  expect(patch).toBeDefined();
  expect(restore(old, patch)).toBe(next);
  expect(patch.tail).toBe('');
  expect(patch.spans[0]!.text).toBe('a'.repeat(12 * 1024));
  expect(restore(next, statePatch(next, old)!)).toBe(old);
});

it('round trips compact score updates and sends a complete snapshot after a missed base', () => {
  const run = nativeClient('fr');
  let base = 0;
  let state = '';
  function call(op: string, args: Record<string, unknown> = {}) {
    const reply = run(op, { base, compactMatches: true, compactState: true, ...args });
    if (reply.base !== undefined) base = reply.base;
    if (reply.statePatch) {
      expect(reply.state).toBeUndefined();
      state = restore(state, reply.statePatch);
    } else if (reply.state) state = reply.state;
    return reply;
  }
  call('init');
  const members = addPlayers(call, ['Maël 🎯', 'Inès']);
  for (let i = 0; i < 10; i++) call('create', { gameId: 'darts', members });
  const id = call('create', { gameId: 'darts', members }).view.match.id;
  const ready = call('board', { id, frame: 'READY' });
  expect(ready.statePatch).toBeUndefined();
  for (const [op, args] of [
    ['board', { frame: '3.4@' }],
    ['board', { frame: 'OUT@OUT@' }],
    ['undo', {}],
    ['pause', {}],
    ['resume', {}],
  ] as const) {
    const reply = call(op, { id, ...args });
    expect(reply.statePatch).toBeDefined();
    const restarted = nativeClient('fr');
    restarted('init', { state });
    expect(restarted('snapshot').export).toEqual(call('snapshot').export);
  }
  const stale = call('undo', { id, base: -1 });
  expect(stale.statePatch).toBeUndefined();
  expect(stale.state).toBeDefined();
  const match = call('match', { id, base: -1 }).view;
  expect(match.matches[0].draftRevision).toEqual(match.match.draftRevision);
});
