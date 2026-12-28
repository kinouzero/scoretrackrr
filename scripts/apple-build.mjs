import { appendFileSync } from 'node:fs';
import { appleCredentials, appStoreClient } from './app-store-connect.mjs';
import pkg from '../package.json' with { type: 'json' };

export const appId = '6852797924';

/** @param {string} version */
export function buildFilter(version) {
  return {
    'filter[app]': appId,
    'filter[preReleaseVersion.platform]': 'IOS',
    'filter[preReleaseVersion.version]': version,
  };
}

/**
 * @param {ReturnType<typeof appStoreClient>} api
 * @param {string} version
 */
export async function nextBuildNumber(api, version) {
  const builds = await api('GET', 'builds', { ...buildFilter(version), limit: '200' });
  // An upload may already occupy a number before it appears in the processed builds list.
  const uploads = await api('GET', `apps/${appId}/buildUploads`, {
    'filter[platform]': 'IOS',
    'filter[cfBundleShortVersionString]': version,
    limit: '200',
  });
  let maximum = 0;
  for (const { attributes } of [...builds, ...uploads]) {
    const value = attributes.version ?? attributes.cfBundleVersion;
    if (typeof value !== 'string' || !/^\d+(?:\.\d+){0,2}$/.test(value))
      throw new Error('Apple returned an invalid build number.');
    maximum = Math.max(maximum, Number(value.split('.')[0]));
  }
  if (!Number.isSafeInteger(maximum + 1)) throw new Error('Apple build number is out of range.');
  return maximum + 1;
}

if (import.meta.main) {
  const number = await nextBuildNumber(appStoreClient(appleCredentials()), pkg.version);
  console.log(`Apple build ${pkg.version} (${number})`);
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `number=${number}\n`);
}
