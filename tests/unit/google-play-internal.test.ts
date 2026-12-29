import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterAll, beforeAll, expect, it, vi } from 'vitest';
import pkg from '../../package.json' with { type: 'json' };
import { publishInternal } from '../../scripts/google-play-internal.mts';

const root = mkdtempSync(join(tmpdir(), 'scoretrackrr-play-'));
const bytes = Buffer.from('signed mobile bundle');
const bundle = { versionCode: 42, sha256: createHash('sha256').update(bytes).digest('hex') };
const env = {
  GITHUB_REPOSITORY: 'kinouzero/scoretrackrr',
  GITHUB_EVENT_NAME: 'push',
  GITHUB_REF: 'refs/tags/v' + pkg.version,
  GITHUB_RUN_NUMBER: '42',
  RUNNER_TEMP: root,
  GOOGLE_PLAY_ACCESS_TOKEN: 'test-token',
  ANDROID_BUNDLE_SHA256: bundle.sha256,
};
const edits = '/androidpublisher/v3/applications/xyz.scoretrackrr.kinou/edits';
const edit = { id: 'abc-123' };
const track = (name = 'internal', code = '41', status = 'completed') => ({
  track: name,
  releases: [{ versionCodes: [code], status }],
});

beforeAll(() => {
  mkdirSync(join(root, 'play'));
  writeFileSync(join(root, 'play', `scoretrackrr-${pkg.version}-42-mobile.aab`), bytes);
});
afterAll(() => rmSync(root, { recursive: true, force: true }));

function fixture(...responses: unknown[]) {
  return vi.fn<typeof fetch>(async (_url, init) => {
    if (init?.method === 'DELETE') return new Response(null, { status: 204 });
    if (!responses.length) throw new Error('Unexpected Play request');
    const response = responses.shift();
    return response instanceof Response ? response : Response.json(response);
  });
}

it.each(['internal', 'qa'])('updates only the discovered internal track (%s)', async (name) => {
  const tracks = [track('production'), track('beta'), track(name)];
  const send = fixture(edit, { tracks }, { bundles: [] }, bundle, track(name, '42'), edit);
  await expect(publishInternal(env, send)).resolves.toContain('Submitted');
  const base = edits + '/' + edit.id;
  expect(
    send.mock.calls.map(([url, init]) => {
      const endpoint = new URL(String(url));
      expect(endpoint.origin).toBe('https://androidpublisher.googleapis.com');
      expect(init?.redirect).toBe('error');
      expect(init?.headers).toMatchObject({ Authorization: 'Bearer test-token' });
      return `${init?.method} ${endpoint.pathname}${endpoint.search}`;
    }),
  ).toEqual([
    'POST ' + edits,
    `GET ${base}/tracks`,
    `GET ${base}/bundles`,
    `POST /upload${base}/bundles?uploadType=media`,
    `PUT ${base}/tracks/${name}`,
    `POST ${base}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW`,
  ]);
  expect(send.mock.calls[3]?.[1]?.body).toEqual(bytes);
  expect(send.mock.calls[3]?.[1]?.headers).toMatchObject({
    'Content-Type': 'application/octet-stream',
  });
  expect(JSON.parse(String(send.mock.calls[4]?.[1]?.body))).toEqual({
    track: name,
    releases: [{ name: pkg.version + ' (42)', versionCodes: ['42'], status: 'completed' }],
  });
});

it('rejects invalid CI inputs and tampered bundles before contacting Play', async () => {
  const send = fixture();
  for (const change of [
    { GITHUB_REPOSITORY: 'other/scoretrackrr' },
    { GITHUB_EVENT_NAME: 'workflow_dispatch' },
    { GITHUB_REF: 'refs/heads/master' },
    { GITHUB_RUN_NUMBER: '2100000001' },
    { GOOGLE_PLAY_ACCESS_TOKEN: '' },
    { ANDROID_BUNDLE_SHA256: '0'.repeat(64) },
  ])
    await expect(publishInternal({ ...env, ...change }, send)).rejects.toThrow();
  expect(send).not.toHaveBeenCalled();
});

it('rejects untrusted edit IDs before using them in a URL', async () => {
  const send = fixture({ id: '../production' });
  await expect(publishInternal(env, send)).rejects.toThrow('edit ID');
  expect(send).toHaveBeenCalledTimes(1);
});

it.each([
  [track('production'), track('beta')],
  [track('internal'), track('qa')],
  [track('internal', '41', 'draft')],
  [track('internal', '43')],
  [{ track: 'internal', releases: [] }],
])('leaves unavailable, ambiguous, draft and newer tracks untouched (%j)', async (...tracks) => {
  const send = fixture(edit, { tracks });
  await expect(publishInternal(env, send)).rejects.toThrow(/internal|track/);
  expect(send.mock.calls.map(([, init]) => init?.method)).toEqual(['POST', 'GET', 'DELETE']);
});

it('reuses an identical upload and skips an identical completed delivery on retry', async () => {
  const uploaded = { bundles: [bundle] };
  const active = track('internal', '42');
  const retry = fixture(edit, { tracks: [track()] }, uploaded, active, edit);
  await publishInternal(env, retry);
  expect(retry.mock.calls.map(([, init]) => init?.method)).toEqual([
    'POST',
    'GET',
    'GET',
    'PUT',
    'POST',
  ]);
  const done = fixture(edit, { tracks: [active] }, uploaded);
  await expect(publishInternal(env, done)).resolves.toContain('Already delivered');
  expect(done.mock.calls.map(([, init]) => init?.method)).toEqual(['POST', 'GET', 'GET', 'DELETE']);
});

it('never commits a conflicting upload or an unexpected Play response', async () => {
  const tracks = [track()];
  const wrong = { ...bundle, sha256: '0'.repeat(64) };
  for (const send of [
    fixture(edit, { tracks }, { bundles: [wrong] }),
    fixture(edit, { tracks }, { bundles: [] }, wrong),
    fixture(edit, { tracks }, { bundles: [] }, { ...bundle, versionCode: 43 }),
    fixture(edit, { tracks: [track('internal', '42')] }, { bundles: [] }),
    fixture(edit, { tracks }, { bundles: [bundle] }, track('production', '42')),
    fixture(edit, { tracks }, { bundles: [bundle] }, track('internal', '45')),
  ]) {
    await expect(publishInternal(env, send)).rejects.toThrow(/bundle|release/);
    expect(send.mock.calls.some(([url]) => String(url).includes(':commit'))).toBe(false);
    expect(send).toHaveBeenLastCalledWith(
      expect.stringMatching(/\/edits\/abc-123$/),
      expect.objectContaining({ method: 'DELETE' }),
    );
  }
});

it('discards the edit on review conflict without resubmitting for review', async () => {
  const send = fixture(
    edit,
    { tracks: [track()] },
    { bundles: [bundle] },
    track('internal', '42'),
    Response.json(
      { error: { details: [{ reason: 'CHANGES_ALREADY_IN_REVIEW' }] } },
      { status: 400 },
    ),
  );
  await expect(publishInternal(env, send)).rejects.toThrow(
    'Wait for the current Google Play review',
  );
  expect(send.mock.calls.filter(([url]) => String(url).includes(':commit'))).toHaveLength(1);
  expect(send.mock.calls.at(-1)?.[1]?.method).toBe('DELETE');
});

it('reports authorization failures without exposing the token or the response body', async () => {
  const send = fixture(new Response('private response', { status: 403 }));
  await expect(publishInternal(env, send)).rejects.toThrow(
    /^Google Play rejected POST edits \(HTTP 403\)\. Check Play Console before retrying\.$/,
  );
  expect(send).toHaveBeenCalledTimes(1);
});
