import { expect, it, vi } from 'vitest';
import { submitReview } from '../../scripts/submit-ios.mts';
import { appId } from '../../scripts/apple-build.mjs';
import notes from '../../ios/AppStore/whats-new.json' with { type: 'json' };

const { version } = notes;
const valid = {
  id: 'build-4',
  attributes: {
    version: '4',
    processingState: 'VALID',
    expired: false,
    usesNonExemptEncryption: false,
  },
};
const draft = { id: 'draft', attributes: { state: 'READY_FOR_REVIEW' } };
const waiting = { id: 'draft', attributes: { state: 'WAITING_FOR_REVIEW' } };
const item = {
  attributes: { state: 'READY_FOR_REVIEW' },
  relationships: { appStoreVersion: { data: { id: 'target' } } },
};
function appVersion(appVersionState: string, versionString = version) {
  return { id: 'target', attributes: { platform: 'IOS', versionString, appVersionState } };
}

function fixture(...responses: unknown[]) {
  const wait = vi.fn(async () => {});
  const api = vi.fn<Parameters<typeof submitReview>[0]>(async () => {
    if (!responses.length) throw new Error('Unexpected request');
    return responses.shift();
  });
  return { api, wait, submit: () => submitReview(api, version, '4', wait) };
}

it('waits for the uploaded iOS build and its declaration, then submits just that build', async () => {
  const previous = appVersion('READY_FOR_DISTRIBUTION', '0.1.0');
  const { api, submit, wait } = fixture(
    [],
    [{ ...valid, attributes: { ...valid.attributes, processingState: 'PROCESSING' } }],
    [{ ...valid, attributes: { ...valid.attributes, usesNonExemptEncryption: null } }],
    [valid],
    [previous],
    [],
    appVersion('PREPARE_FOR_SUBMISSION'),
    null,
    [
      { id: 'fr', attributes: { locale: 'fr-FR' } },
      { id: 'en', attributes: { locale: 'en-US', whatsNew: 'Approved text' } },
    ],
    {},
    null,
    draft,
    {},
    [item],
    valid,
    waiting,
  );
  expect(await submit()).toBe('Submitted to App Review');
  expect(wait).toHaveBeenCalledTimes(3);
  expect(api).toHaveBeenCalledWith('GET', 'builds', {
    'filter[app]': appId,
    'filter[preReleaseVersion.version]': version,
    'filter[preReleaseVersion.platform]': 'IOS',
    'filter[version]': '4',
  });
  const writes = api.mock.calls.filter(([method]) => method !== 'GET');
  expect(writes.map(([method, path]) => [method, path])).toEqual([
    ['POST', 'appStoreVersions'],
    ['PATCH', 'appStoreVersionLocalizations/fr'],
    ['PATCH', 'appStoreVersions/target/relationships/build'],
    ['POST', 'reviewSubmissions'],
    ['POST', 'reviewSubmissionItems'],
    ['PATCH', 'reviewSubmissions/draft'],
  ]);
  expect(writes[0]?.[2]).toMatchObject({
    attributes: { platform: 'IOS', versionString: version },
    relationships: { app: { data: { id: appId } } },
  });
  expect(writes[1]?.[2]).toMatchObject({ attributes: { whatsNew: notes['fr-FR'] } });
  expect(writes[2]?.[2]).toEqual({ type: 'builds', id: 'build-4' });
  expect(writes[4]?.[2]).toMatchObject({
    relationships: {
      reviewSubmission: { data: { id: 'draft' } },
      appStoreVersion: { data: { id: 'target' } },
    },
  });
  expect(writes[5]?.[2]).toMatchObject({ attributes: { submitted: true } });
});

it('can submit a new build after the owner has withdrawn the previous review', async () => {
  const { api, submit } = fixture(
    [valid],
    [appVersion('DEVELOPER_REJECTED')],
    [],
    { id: 'build-3' },
    undefined,
    draft,
    {},
    [item],
    valid,
    waiting,
  );
  expect(await submit()).toBe('Submitted to App Review');
  expect(api).toHaveBeenCalledWith('PATCH', 'appStoreVersions/target/relationships/build', {
    type: 'builds',
    id: 'build-4',
  });
});

it('resumes a prepared review for the same version and build without creating another draft', async () => {
  const { api, submit } = fixture(
    [valid],
    [appVersion('READY_FOR_REVIEW')],
    [draft],
    [item],
    valid,
    [item],
    valid,
    waiting,
  );
  await submit();
  expect(api.mock.calls.filter(([method]) => method !== 'GET')).toHaveLength(1);
});

it('recognizes the same build if Apple accepted a previous submission before a timeout', async () => {
  const { api, submit } = fixture([valid], [appVersion('IN_REVIEW')], valid);
  expect(await submit()).toBe('Already submitted');
  expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
});

it.each([
  ['another build in review', [[valid], [appVersion('WAITING_FOR_REVIEW')], { id: 'build-3' }]],
  ['another active submission', [[valid], [appVersion('PREPARE_FOR_SUBMISSION')], [waiting]]],
  ['a mixed draft', [[valid], [appVersion('READY_FOR_REVIEW')], [draft], [item, item]]],
  [
    'a different draft build',
    [[valid], [appVersion('READY_FOR_REVIEW')], [draft], [item], { id: 'build-3' }],
  ],
  ['an expired build', [[{ ...valid, attributes: { ...valid.attributes, expired: true } }]]],
  ['a different build', [[{ ...valid, attributes: { ...valid.attributes, version: '3' } }]]],
] as const)('leaves %s untouched', async (_, responses) => {
  const { api, submit } = fixture(...responses);
  await expect(submit()).rejects.toThrow(/review|build|submission/i);
  expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
});

it('refuses submission if a new item is added before the final confirmation', async () => {
  const { api, submit } = fixture(
    [valid],
    [appVersion('PREPARE_FOR_SUBMISSION')],
    [],
    valid,
    draft,
    {},
    [item, item],
  );
  await expect(submit()).rejects.toThrow(/draft contains/);
  expect(api).not.toHaveBeenCalledWith('PATCH', 'reviewSubmissions/draft', expect.anything());
});

it('times out without answering export compliance on behalf of the owner', async () => {
  const api = vi
    .fn()
    .mockResolvedValue([
      { ...valid, attributes: { ...valid.attributes, usesNonExemptEncryption: null } },
    ]);
  await expect(submitReview(api, version, '4', async () => {})).rejects.toThrow(
    /export compliance/,
  );
  expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
});
