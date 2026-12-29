import { expect } from 'vitest';
import { createSession } from '../../src/native';
import type { Lang } from '../../src/native/types';

// Keep one isolated engine per client. Some tests inspect a cloud file before
// init or need to restart with an exact copy of the last saved state.
export function nativeClient(lang: Lang = 'en') {
  const request = createSession();
  return (op: string, input: Record<string, unknown> = {}, ok = true) => {
    const reply = JSON.parse(request(JSON.stringify({ op, lang, ...input })));
    const message = [op, input.action, reply.error].filter(Boolean).join(' ');
    expect(reply.ok, message).toBe(ok);
    if (!ok || op === 'insights') expect(reply.state, message).toBeUndefined();
    return reply;
  };
}

export type NativeClient = ReturnType<typeof nativeClient>;

export function openSession(lang: Lang = 'en') {
  const call = nativeClient(lang);
  call('init');
  return call;
}

export function addPlayers(call: NativeClient, roster: number | string[]) {
  const names =
    typeof roster === 'number' ? Array.from({ length: roster }, (_, i) => 'P' + i) : roster;
  return names.map((name) => {
    const { savedId } = call('player', { name });
    expect(savedId, 'Missing player ID for ' + name).toBeTypeOf('string');
    return savedId as string;
  });
}
