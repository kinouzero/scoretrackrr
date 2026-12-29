import { generateKeyPairSync } from 'node:crypto';
import { expect, it, vi } from 'vitest';
import { appId, nextBuildNumber, verifyAppleTarget } from '../../scripts/apple-build.mjs';
import { appStoreClient } from '../../scripts/app-store-connect.mjs';

const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const credentials = {
  keyId: 'TESTKEY001',
  issuerId: '00000000-0000-0000-0000-000000000001',
  privateKey: privateKey.export({ type: 'pkcs8', format: 'pem' }).toString(),
};

function fixture(...responses: Response[]) {
  const request = vi.fn<typeof fetch>();
  const wait = vi.fn();
  for (const response of responses) request.mockResolvedValueOnce(response);
  return { api: appStoreClient(credentials, request, wait), request, wait };
}

const destination = { GITHUB_REPOSITORY: 'kinouzero/scoretrackrr', IOS_APP_ID: '6853679433' };
const record = { id: destination.IOS_APP_ID, attributes: { bundleId: 'xyz.scoretrackrr.kinou' } };

it('checks the Apple record against the project before delivery or review', async () => {
  const { api, request } = fixture(Response.json({ data: record }));
  await verifyAppleTarget(api, destination);
  expect(new URL(String(request.mock.calls[0]?.[0])).pathname).toBe('/v1/apps/6853679433');
});

it.each([
  { IOS_APP_ID: '' },
  { IOS_APP_ID: '6853680478' },
  { GITHUB_REPOSITORY: 'other/scoretrackrr' },
])('rejects a mismatched release environment %j before contacting Apple', async (change) => {
  const { api, request } = fixture();
  await expect(verifyAppleTarget(api, { ...destination, ...change })).rejects.toThrow(/IOS_APP_ID/);
  expect(request).not.toHaveBeenCalled();
});

it.each([
  { ...record, id: '6853680478' },
  { ...record, attributes: { bundleId: 'xyz.canabicultarr.kinou' } },
  null,
])('rejects an incorrect or missing Apple record %j', async (data) => {
  const { api } = fixture(Response.json({ data }));
  await expect(verifyAppleTarget(api, destination)).rejects.toThrow(/bundle ID/);
});

function builds(versions: readonly string[], next?: string) {
  return Response.json({
    data: versions.map((version) => ({ attributes: { version } })),
    links: { next },
  });
}

it.each([
  [[], [], 1],
  [['3'], [], 4],
  [['9', '12', '10'], ['11'], 13],
  [['3'], ['4'], 5],
  [[], ['2.1.3'], 3],
] as const)(
  'numbers builds after processed %j and processing %j',
  async (versions, pending, expected) => {
    const uploads = pending.map((cfBundleVersion) => ({
      attributes: { cfBundleVersion, state: { state: 'PROCESSING' } },
    }));
    const { api } = fixture(builds(versions), Response.json({ data: uploads }));
    await expect(nextBuildNumber(api, '1.2.3')).resolves.toBe(expected);
  },
);

it('aborts when another upload took the planned number during signing', async () => {
  const { api } = fixture(
    builds(['3']),
    Response.json({ data: [{ attributes: { cfBundleVersion: '4' } }] }),
  );
  await expect(nextBuildNumber(api, '1.2.3', '4')).rejects.toThrow(/build number changed/);
});

it('blocks redelivery of an Apple reservation even before the binary arrives', async () => {
  const reservation = {
    type: 'buildUploads',
    id: 'reserved-build',
    attributes: {
      platform: 'IOS',
      cfBundleShortVersionString: '0.2.0',
      cfBundleVersion: '5',
      state: { state: 'AWAITING_UPLOAD' },
      uploadedDate: null,
    },
  };
  const { api } = fixture(
    builds(['4']),
    Response.json({ data: [reservation] }),
    builds(['4']),
    Response.json({ data: [reservation] }),
  );
  // A retry is pinned to the original build. Only a new release run may advance it.
  await expect(nextBuildNumber(api, '0.2.0', '5')).rejects.toThrow(/build number changed/);
  await expect(nextBuildNumber(api, '0.2.0')).resolves.toBe(6);
});

it('keeps the original app, iOS and version filters and only forwards the pagination cursor', async () => {
  const { api, request } = fixture(
    builds(['2'], 'https://other.invalid/path?cursor=a%2Bb&filter[app]=other'),
    builds(['10']),
    Response.json({ data: [] }),
  );
  await expect(nextBuildNumber(api, '1.2.3')).resolves.toBe(11);
  const filters = {
    'filter[app]': appId,
    'filter[preReleaseVersion.platform]': 'IOS',
    'filter[preReleaseVersion.version]': '1.2.3',
    limit: '200',
  };
  const queries = request.mock.calls.map(([input, options]) => {
    const url = new URL(String(input));
    expect(url.origin).toBe('https://api.appstoreconnect.apple.com');
    expect(options).toMatchObject({ method: 'GET', redirect: 'error' });
    return [url.pathname, Object.fromEntries(url.searchParams)];
  });
  expect(queries).toEqual([
    ['/v1/builds', filters],
    ['/v1/builds', { ...filters, cursor: 'a+b' }],
    [
      `/v1/apps/${appId}/buildUploads`,
      {
        'filter[platform]': 'IOS',
        'filter[cfBundleShortVersionString]': '1.2.3',
        limit: '200',
      },
    ],
  ]);
});

it.each([
  ['invalid raw value', 'Apple returned an invalid build number.'],
  [String(Number.MAX_SAFE_INTEGER), 'Apple build number is out of range.'],
])('fails closed on unusable build number %s', async (version, message) => {
  const { api } = fixture(builds(['3', version]), Response.json({ data: [] }));
  await expect(nextBuildNumber(api, '1.2.3')).rejects.toThrow(new Error(message));
});

it('rejects repeated pagination cursors instead of selecting a partial result', async () => {
  const next = 'https://example.invalid/?cursor=loop';
  const { api, request } = fixture(builds(['1'], next), builds(['2'], next));
  await expect(api('GET', 'builds')).rejects.toThrow(/Invalid Apple pagination/);
  expect(request).toHaveBeenCalledTimes(2);
});

it('bounds retries for throttled or unavailable reads and discards non-JSON errors', async () => {
  const { api, request, wait } = fixture(
    new Response(null, { status: 429, headers: { 'Retry-After': '900' } }),
    new Response(null, { status: 503 }),
    new Response('private response', { status: 502 }),
  );
  await expect(api('GET', 'builds')).rejects.toThrow(
    /^Apple rejected GET builds \(HTTP 502 *\)\. Check App Store Connect\.$/,
  );
  expect(request).toHaveBeenCalledTimes(3);
  expect(wait.mock.calls).toEqual([[60000], [2000]]);
});

it.each([
  [200, 'private response'],
  [400, JSON.stringify({ errors: { detail: 'private details' } })],
  [403, JSON.stringify({ errors: [null, { code: ['PRIVATE'], detail: 'private details' }] })],
] as const)(
  'reports malformed HTTP %i responses without exposing their contents',
  async (status, body) => {
    const { api } = fixture(new Response(body, { status }));
    const result = api('GET', 'builds');
    await expect(result).rejects.toThrow(/Apple/);
    await expect(result).rejects.not.toThrow(/private/i);
  },
);

it.each([
  ['POST', 503],
  ['PATCH', 429],
] as const)(
  'never replays a failed %s or exposes raw Apple error details',
  async (method, status) => {
    const errors = [{ code: 'API_ERROR', detail: 'private details' }, { code: 'private text' }];
    const { api, request, wait } = fixture(Response.json({ errors }, { status }));
    await expect(api(method, 'reviewSubmissions', { type: 'reviewSubmissions' })).rejects.toThrow(
      new Error(
        `Apple rejected ${method} reviewSubmissions (HTTP ${status} API_ERROR). Check App Store Connect.`,
      ),
    );
    expect(request).toHaveBeenCalledTimes(1);
    expect(wait).not.toHaveBeenCalled();
  },
);
