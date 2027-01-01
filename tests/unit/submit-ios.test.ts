import { expect, it, vi } from 'vitest';
import { publishProcessedBuild, submitReview } from '../../scripts/submit-ios.mts';
import { appId } from '../../scripts/apple-build.mjs';
import notes from '../../ios/AppStore/whats-new.json' with { type: 'json' };
import pkg from '../../package.json' with { type: 'json' };

const { version } = pkg;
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
function appVersion(appVersionState: string, versionString = version, selected?: string) {
  return {
    id: 'target',
    attributes: { platform: 'IOS', versionString, appVersionState, releaseType: 'AFTER_APPROVAL' },
    relationships: { build: { data: selected ? { type: 'builds', id: selected } : null } },
  };
}

function fixture(...responses: unknown[]) {
  const wait = vi.fn(async () => {});
  const api = vi.fn<Parameters<typeof submitReview>[0]>(async () => {
    if (!responses.length) throw new Error('Unexpected request');
    return responses.shift();
  });
  return {
    api,
    wait,
    submit: (verified = false) => submitReview(api, version, '4', wait, verified),
  };
}

it('checks the exact TestFlight build without opening or editing an App Review submission', async () => {
  const { api, wait } = fixture([valid]);
  expect(await publishProcessedBuild(api, version, '4', wait, true, true)).toBe('TestFlight only');
  expect(api).toHaveBeenCalledTimes(1);
  expect(api.mock.calls[0]?.slice(0, 2)).toEqual(['GET', 'builds']);
});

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
    attributes: { platform: 'IOS', versionString: version, releaseType: 'AFTER_APPROVAL' },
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

it('enables automatic release on an editable version without a selected build', async () => {
  const automatic = appVersion('PREPARE_FOR_SUBMISSION');
  const manual = { ...automatic, attributes: { ...automatic.attributes, releaseType: 'MANUAL' } };
  const { api, submit } = fixture(
    [valid],
    [manual],
    [],
    automatic,
    undefined,
    draft,
    {},
    [item],
    valid,
    waiting,
  );
  expect(await submit()).toBe('Submitted to App Review');
  expect(api).toHaveBeenCalledWith('PATCH', 'appStoreVersions/target', {
    type: 'appStoreVersions',
    id: 'target',
    attributes: { releaseType: 'AFTER_APPROVAL' },
  });
  expect(api).toHaveBeenCalledWith('PATCH', 'appStoreVersions/target/relationships/build', {
    type: 'builds',
    id: valid.id,
  });
});

it.each([
  ['SCHEDULED', null],
  ['MANUAL', '2030-01-01T10:00:00Z'],
])('preserves release timing (%s, %s)', async (releaseType, earliestReleaseDate) => {
  const current = appVersion('PREPARE_FOR_SUBMISSION', version, valid.id);
  const scheduled = {
    ...current,
    attributes: { ...current.attributes, releaseType, earliestReleaseDate },
  };
  const { api, submit } = fixture([valid], [scheduled], [], draft, {}, [item], valid, waiting);
  expect(await submit()).toBe('Submitted to App Review');
  expect(api).not.toHaveBeenCalledWith('PATCH', 'appStoreVersions/target', expect.anything());
});

it('can submit a new build after the owner has withdrawn the previous review', async () => {
  const { api, submit } = fixture(
    [valid],
    [appVersion('DEVELOPER_REJECTED', version, 'build-3')],
    [],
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
    [appVersion('READY_FOR_REVIEW', version, valid.id)],
    [draft],
    [item],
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

it.each(['WAITING_FOR_REVIEW', 'IN_REVIEW'])(
  'keeps the previous review intact for a new TestFlight build during %s',
  async (state) => {
    const { api, wait } = fixture([valid], [appVersion(state, version, 'build-3')], {
      id: 'build-3',
    });
    const outcome = await publishProcessedBuild(api, version, '4', wait);
    expect(outcome).toMatch(/^::warning::Another build is in App Review/);
    expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
  },
);

it('still rejects an ambiguous submission instead of reporting TestFlight success', async () => {
  const { api, wait } = fixture([valid], [appVersion('PREPARE_FOR_SUBMISSION')], [waiting]);
  await expect(publishProcessedBuild(api, version, '4', wait)).rejects.toThrow(
    /pending iOS submission/,
  );
});

it.each(['WAITING_FOR_REVIEW', 'IN_REVIEW'])(
  'keeps a new version on TestFlight while its predecessor is %s',
  async (state) => {
    const { api, wait } = fixture(
      [valid],
      [appVersion(state, '0.2.0', 'previous-build')],
      [{ id: 'previous-review', attributes: { state } }],
      [{ ...item, attributes: { state } }],
    );
    expect(await publishProcessedBuild(api, version, '4', wait)).toMatch(
      /^::warning::Another build is in App Review/,
    );
    expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
  },
);

it('does not hide a mixed submission when the previous version is in review', async () => {
  const { api, wait } = fixture(
    [valid],
    [appVersion('WAITING_FOR_REVIEW', '0.2.0', 'previous-build')],
    [waiting],
    [item, item],
  );
  await expect(publishProcessedBuild(api, version, '4', wait)).rejects.toThrow(
    /pending iOS submission/,
  );
  expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
});

it.each([
  ['another build in review', [[valid], [appVersion('WAITING_FOR_REVIEW')], { id: 'build-3' }]],
  ['another active submission', [[valid], [appVersion('PREPARE_FOR_SUBMISSION')], [waiting]]],
  ['a mixed draft', [[valid], [appVersion('READY_FOR_REVIEW')], [draft], [item, item]]],
  [
    'a different draft build',
    [[valid], [appVersion('READY_FOR_REVIEW', version, 'build-3')], [draft], [item]],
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
    [appVersion('PREPARE_FOR_SUBMISSION', version, valid.id)],
    [],
    draft,
    {},
    [item, item],
  );
  await expect(submit()).rejects.toThrow(/draft contains/);
  expect(api).not.toHaveBeenCalledWith('PATCH', 'reviewSubmissions/draft', expect.anything());
});

it('applies the verified exemption once and waits for confirmation on the same build', async () => {
  const missing = { ...valid, attributes: { ...valid.attributes, usesNonExemptEncryption: null } };
  const { api, submit, wait } = fixture(
    [missing],
    valid,
    [missing],
    [valid],
    [appVersion('IN_REVIEW')],
    valid,
  );
  expect(await submit(true)).toBe('Already submitted');
  expect(wait).toHaveBeenCalledTimes(2);
  expect(api.mock.calls.filter(([method]) => method !== 'GET')).toEqual([
    [
      'PATCH',
      'builds/build-4',
      {
        type: 'builds',
        id: valid.id,
        attributes: { usesNonExemptEncryption: false },
      },
    ],
  ]);
});

it.each([true, undefined, 'false'])(
  'leaves an unexpected declaration (%s) untouched',
  async (value) => {
    const { api, submit } = fixture([
      { ...valid, attributes: { ...valid.attributes, usesNonExemptEncryption: value } },
    ]);
    await expect(submit(true)).rejects.toThrow(/export compliance/);
    expect(api.mock.calls.every(([method]) => method === 'GET')).toBe(true);
  },
);

it('stops if Apple confirms a different build after the declaration', async () => {
  const { api, submit } = fixture(
    [{ ...valid, attributes: { ...valid.attributes, usesNonExemptEncryption: null } }],
    valid,
    [{ ...valid, id: 'another-build' }],
  );
  await expect(submit(true)).rejects.toThrow(/requested build/);
  expect(api.mock.calls.filter(([method]) => method !== 'GET')).toHaveLength(1);
});

it('times out without answering export compliance when the IPA has not been verified', async () => {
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
