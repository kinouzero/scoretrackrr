import { appendFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';
import pkg from '../package.json' with { type: 'json' };
import releaseNotes from '../ios/AppStore/whats-new.json' with { type: 'json' };
import { appleCredentials, appStoreClient } from './app-store-connect.mjs';
import { appId, buildFilter, verifyAppleTarget } from './apple-build.mjs';

type Api = ReturnType<typeof appStoreClient>;
type Version = {
  id: string;
  attributes: {
    versionString: string;
    appVersionState: string;
    platform: string;
    releaseType: 'MANUAL' | 'AFTER_APPROVAL' | 'SCHEDULED' | null;
    earliestReleaseDate?: string | null;
  };
  relationships?: { build?: { data?: { id: string } | null } };
};
const app = { data: { type: 'apps', id: appId } };
const platform = 'IOS';
class ReviewInProgress extends Error {
  constructor() {
    super('Another build is in App Review. The new build is available for testing only.');
  }
}

async function processedBuild(
  api: Api,
  version: string,
  number: string,
  wait: () => Promise<void>,
  verifiedExemption: boolean,
) {
  let pendingDeclaration: string | undefined;
  for (let attempt = 0; attempt < 80; attempt++) {
    if (attempt) await wait();
    const matches = await api('GET', 'builds', {
      ...buildFilter(version),
      'filter[version]': number,
    });
    if (!matches.length) continue;
    const [build] = matches;
    if (
      matches.length !== 1 ||
      build.attributes.version !== number ||
      typeof build.id !== 'string' ||
      !/^[a-zA-Z0-9_-]+$/.test(build.id) ||
      (pendingDeclaration && build.id !== pendingDeclaration)
    )
      throw new Error('Apple did not return exactly the requested build.');
    const { processingState, expired, usesNonExemptEncryption } = build.attributes;
    if (processingState === 'PROCESSING') continue;
    if (processingState !== 'VALID' || expired !== false)
      throw new Error('The uploaded build is invalid or expired. Check Apple processing errors.');
    if (usesNonExemptEncryption === false) return build.id as string;
    if (usesNonExemptEncryption !== null)
      throw new Error(
        'Unexpected Apple export compliance response. Check the build before retrying.',
      );
    if (!pendingDeclaration) {
      pendingDeclaration = build.id;
      if (verifiedExemption) {
        console.log(
          'Applying the verified IPA export declaration and waiting for Apple confirmation.',
        );
        await api('PATCH', `builds/${build.id}`, {
          type: 'builds',
          id: build.id,
          attributes: { usesNonExemptEncryption: false },
        });
      } else {
        console.warn(
          '::warning::No verified IPA declaration. Check export compliance in App Store Connect.',
        );
      }
    }
  }
  if (pendingDeclaration)
    throw new Error('Complete export compliance in App Store Connect and rerun the review job.');
  throw new Error('Build processing has not finished. Rerun the review job after Apple finishes.');
}

async function prepareNotes(api: Api, version: Version) {
  const localizations = await api(
    'GET',
    `appStoreVersions/${version.id}/appStoreVersionLocalizations`,
  );
  if (!localizations.length) throw new Error('Prepare the app localizations in App Store Connect.');
  for (const { id, attributes } of localizations) {
    if (attributes.whatsNew?.trim()) continue;
    const text = Object.entries(releaseNotes).find(([key]) => key === attributes.locale)?.[1];
    if (releaseNotes.version !== version.attributes.versionString || !text?.trim())
      throw new Error(
        "Complete What's New in App Store Connect or supply matching ios/AppStore/whats-new.json notes.",
      );
    await api('PATCH', `appStoreVersionLocalizations/${id}`, {
      type: 'appStoreVersionLocalizations',
      id,
      attributes: { whatsNew: text },
    });
  }
}

function reviewItems(api: Api, submissionId: string) {
  return api('GET', `reviewSubmissions/${submissionId}/items`, {
    include: 'appStoreVersion',
  });
}

async function checkItems(api: Api, submissionId: string, versionId?: string) {
  const items = await reviewItems(api, submissionId);
  if (!items.length) return false;
  const [item] = items;
  if (
    !versionId ||
    items.length !== 1 ||
    item.attributes.state !== 'READY_FOR_REVIEW' ||
    item.relationships?.appStoreVersion?.data?.id !== versionId
  )
    throw new Error(
      'The draft contains a different or unresolved review item. No submission was sent.',
    );
  return true;
}

export async function submitReview(
  api: Api,
  version: string,
  number: string,
  wait: () => Promise<void> = () => sleep(30000),
  verifiedExemption = false,
  testFlightOnly = false,
) {
  if (!/^[1-9]\d*$/.test(number))
    throw new Error('The uploaded build number is missing or invalid.');
  const buildId = await processedBuild(api, version, number, wait, verifiedExemption);
  if (testFlightOnly) return 'TestFlight only';
  const versions: Version[] = await api('GET', `apps/${appId}/appStoreVersions`, {
    'filter[platform]': platform,
    include: 'build',
    'fields[appStoreVersions]':
      'appVersionState,build,earliestReleaseDate,platform,releaseType,versionString',
    'fields[builds]': 'version',
    limit: '200',
  });
  const current = versions.find(({ attributes }) => attributes.versionString === version);
  const state = current?.attributes.appVersionState;
  const selectedBuild = async (id: string) =>
    (await api('GET', `appStoreVersions/${id}/relationships/build`))?.id;

  // Apple marks a version DEVELOPER_REJECTED after its owner withdraws the submission.
  if (
    current &&
    state !== 'PREPARE_FOR_SUBMISSION' &&
    state !== 'READY_FOR_REVIEW' &&
    state !== 'DEVELOPER_REJECTED'
  ) {
    if (
      state &&
      [
        'WAITING_FOR_REVIEW',
        'IN_REVIEW',
        'ACCEPTED',
        'PENDING_APPLE_RELEASE',
        'PENDING_DEVELOPER_RELEASE',
        'PROCESSING_FOR_DISTRIBUTION',
        'READY_FOR_DISTRIBUTION',
      ].includes(state)
    ) {
      const selected = await selectedBuild(current.id);
      if (selected === buildId) return 'Already submitted';
      if (selected && (state === 'WAITING_FOR_REVIEW' || state === 'IN_REVIEW'))
        throw new ReviewInProgress();
    }
    throw new Error(
      `Version ${version} cannot be edited. Check its review status or publish a new version. Existing reviews are never withdrawn.`,
    );
  }

  const pending = await api('GET', `apps/${appId}/reviewSubmissions`, {
    'filter[platform]': platform,
    'filter[state]':
      'READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING,COMPLETING',
  });
  // A new version may reach TestFlight before Apple finishes reviewing the previous one.
  const pendingState = pending[0]?.attributes.state;
  if (
    !current &&
    pending.length === 1 &&
    (pendingState === 'WAITING_FOR_REVIEW' || pendingState === 'IN_REVIEW')
  ) {
    const items = await reviewItems(api, pending[0].id);
    const previous = versions.find(
      ({ id }) => id === items[0]?.relationships?.appStoreVersion?.data?.id,
    );
    if (
      items.length === 1 &&
      previous &&
      previous.attributes.appVersionState === pendingState &&
      previous.relationships?.build?.data?.id
    )
      throw new ReviewInProgress();
  }
  if (pending.length > 1 || (pending.length && pendingState !== 'READY_FOR_REVIEW'))
    throw new Error('Resolve the pending iOS submission in App Store Connect first.');
  let draft = pending[0];
  const attached = draft && (await checkItems(api, draft.id, current?.id));
  const target: Version =
    current ??
    (await api('POST', 'appStoreVersions', {
      type: 'appStoreVersions',
      attributes: { platform, versionString: version, releaseType: 'AFTER_APPROVAL' },
      relationships: { app },
    }));
  if (target.attributes.versionString !== version || target.attributes.platform !== platform)
    throw new Error('Unexpected Apple version or platform.');
  // An editable version may have no build yet. Read the included relationship instead
  // of requesting a separate linkage resource that might not exist at this point.
  const selected = current?.relationships?.build?.data?.id;
  if ((attached || state === 'READY_FOR_REVIEW') && selected !== buildId)
    throw new Error(
      'The existing review draft is for another build. Check the draft before retrying.',
    );
  if (versions.some(({ attributes }) => attributes.appVersionState === 'READY_FOR_DISTRIBUTION'))
    await prepareNotes(api, target);
  const { releaseType, earliestReleaseDate } = target.attributes;
  if (current && !earliestReleaseDate && (releaseType === 'MANUAL' || releaseType === null)) {
    const updated = await api('PATCH', `appStoreVersions/${target.id}`, {
      type: 'appStoreVersions',
      id: target.id,
      attributes: { releaseType: 'AFTER_APPROVAL' },
    });
    if (updated?.id !== target.id || updated.attributes?.releaseType !== 'AFTER_APPROVAL')
      throw new Error('Apple did not confirm automatic release after approval.');
  }
  if (selected !== buildId)
    await api('PATCH', `appStoreVersions/${target.id}/relationships/build`, {
      type: 'builds',
      id: buildId,
    });

  if (!draft)
    draft = await api('POST', 'reviewSubmissions', {
      type: 'reviewSubmissions',
      attributes: { platform },
      relationships: { app },
    });
  if (!attached)
    await api('POST', 'reviewSubmissionItems', {
      type: 'reviewSubmissionItems',
      relationships: {
        reviewSubmission: { data: { type: 'reviewSubmissions', id: draft.id } },
        appStoreVersion: { data: { type: 'appStoreVersions', id: target.id } },
      },
    });

  // Someone can edit the draft in App Store Connect while CI prepares it.
  if (!(await checkItems(api, draft.id, target.id)) || (await selectedBuild(target.id)) !== buildId)
    throw new Error('Review contents changed before submission. Check the draft and retry.');
  const submitted = await api('PATCH', `reviewSubmissions/${draft.id}`, {
    type: 'reviewSubmissions',
    id: draft.id,
    attributes: { submitted: true },
  });
  if (
    !['WAITING_FOR_REVIEW', 'IN_REVIEW', 'COMPLETING', 'COMPLETE'].includes(
      submitted.attributes.state,
    )
  )
    throw new Error('Apple did not confirm the submission. Check its status in App Store Connect.');
  return 'Submitted to App Review';
}

// A processed build can be tested while a previous build is still in review.
// Keep all other review failures fatal, including ambiguous drafts.
export async function publishProcessedBuild(...args: Parameters<typeof submitReview>) {
  try {
    return await submitReview(...args);
  } catch (error) {
    if (!(error instanceof ReviewInProgress)) throw error;
    return '::warning::' + error.message;
  }
}

if (import.meta.main) {
  if (
    process.env.GITHUB_EVENT_NAME !== 'push' ||
    process.env.GITHUB_REF !== 'refs/tags/v' + pkg.version
  )
    throw new Error('App Review requires a pushed version tag matching package.json.');
  const number = process.env.MOBILE_BUILD_NUMBER ?? '';
  const api = appStoreClient(appleCredentials());
  await verifyAppleTarget(api, process.env);
  const result = await publishProcessedBuild(
    api,
    pkg.version,
    number,
    undefined,
    process.env.IPA_USES_NON_EXEMPT_ENCRYPTION === 'false',
    process.env.TESTFLIGHT_ONLY === 'true',
  );
  if (process.env.GITHUB_OUTPUT && result.startsWith('::warning::'))
    appendFileSync(process.env.GITHUB_OUTPUT, 'deferred=true\n');
  console.log(`${result} — Scoretrackrr ${pkg.version} (${number})`);
}
