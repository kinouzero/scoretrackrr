import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import pkg from '../package.json' with { type: 'json' };

type Bundle = { versionCode: number; sha256: string };
type Track = { track: string; releases?: { status: string; versionCodes: string[] }[] };
const edits = `/androidpublisher/v3/applications/${pkg.appId}/edits`;

function activeBuild(track: Track) {
  const [release] = track.releases ?? [];
  if (
    track.releases?.length !== 1 ||
    release?.status !== 'completed' ||
    !Array.isArray(release.versionCodes) ||
    release.versionCodes.length !== 1 ||
    !/^[1-9]\d*$/.test(release.versionCodes[0] ?? '')
  )
    throw new Error('Expected one completed internal release. Check the track in Play Console.');
  return Number(release.versionCodes[0]);
}

export async function publishInternal(env: NodeJS.ProcessEnv, send = fetch) {
  const number = env.GITHUB_RUN_NUMBER ?? '';
  if (
    env.GITHUB_REPOSITORY !== 'kinouzero/scoretrackrr' ||
    env.GITHUB_EVENT_NAME !== 'push' ||
    env.GITHUB_REF !== 'refs/tags/v' + pkg.version ||
    !/^[1-9]\d{0,9}$/.test(number) ||
    Number(number) > 2_100_000_000
  )
    throw new Error('Expected a Scoretrackrr release tag and a valid Android build number.');
  if (!env.RUNNER_TEMP || !env.GOOGLE_PLAY_ACCESS_TOKEN)
    throw new Error('Missing Google Play job configuration.');

  const file = `scoretrackrr-${pkg.version}-${number}-mobile.aab`;
  const bundle = await readFile(join(env.RUNNER_TEMP, 'play', file));
  const digest = createHash('sha256').update(bundle).digest('hex');
  if (!bundle.length || digest !== env.ANDROID_BUNDLE_SHA256)
    throw new Error('The downloaded bundle does not match the Android signing job.');

  async function request<T>(
    method: 'GET' | 'POST' | 'PUT' | 'DELETE',
    path: string,
    data?: Record<string, unknown> | Buffer<ArrayBuffer>,
  ): Promise<T> {
    const upload = Buffer.isBuffer(data);
    const prefix = upload ? '/upload' : '';
    const response = await send(`https://androidpublisher.googleapis.com${prefix}${edits}${path}`, {
      method,
      redirect: 'error',
      signal: AbortSignal.timeout(upload ? 120_000 : 30_000),
      headers: {
        Authorization: `Bearer ${env.GOOGLE_PLAY_ACCESS_TOKEN}`,
        'Content-Type': upload ? 'application/octet-stream' : 'application/json',
      },
      body: upload ? data : JSON.stringify(data),
    });
    if (!response.ok) {
      const failure = await response.json().catch(() => null);
      const details = failure?.error?.details;
      if (
        Array.isArray(details) &&
        details.some((detail) => detail?.reason === 'CHANGES_ALREADY_IN_REVIEW')
      )
        throw new Error('Wait for the current Google Play review to finish, then retry this job.');
      throw new Error(
        `Google Play rejected ${method} ${path || 'edits'} (HTTP ${response.status}). Check Play Console before retrying.`,
      );
    }
    // Discarding an edit can return an empty response.
    return JSON.parse((await response.text()) || '{}');
  }

  const { id } = await request<{ id: string }>('POST', '', {});
  if (typeof id !== 'string' || !/^[a-zA-Z0-9_-]+$/.test(id))
    throw new Error('Google Play did not return a valid edit ID.');
  const edit = '/' + id;
  let committed = false;
  try {
    // Google documents "qa". Some Play Console apps expose the default track as "internal".
    const { tracks } = await request<{ tracks: Track[] }>('GET', edit + '/tracks');
    const candidates = tracks.filter(({ track }) => track === 'internal' || track === 'qa');
    const [target] = candidates;
    if (!target || candidates.length !== 1)
      throw new Error('Cannot identify a unique internal test track. Check Play Console.');
    const current = activeBuild(target);
    const code = Number(number);
    if (current > code) throw new Error('A newer internal build is already active.');

    const { bundles } = await request<{ bundles: Bundle[] }>('GET', edit + '/bundles');
    const existing = bundles.find((item) => item.versionCode === code);
    if (current === code && !existing) throw new Error('Cannot verify the active bundle.');
    const result =
      existing ?? (await request<Bundle>('POST', edit + '/bundles?uploadType=media', bundle));
    if (result.versionCode !== code || result.sha256 !== digest)
      throw new Error('The Google Play version code or bundle checksum differs from this build.');
    if (current === code) return 'Already delivered to internal testing';

    const updated = await request<Track>('PUT', edit + '/tracks/' + target.track, {
      track: target.track,
      releases: [
        { name: `${pkg.version} (${number})`, versionCodes: [number], status: 'completed' },
      ],
    });
    if (updated.track !== target.track || activeBuild(updated) !== code)
      throw new Error('Google Play returned an unexpected release. Abandoning the edit.');

    // The default commit behavior can cancel a review that is already in progress.
    await request('POST', edit + ':commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW');
    committed = true;
    return 'Submitted to Google Play internal testing';
  } finally {
    if (!committed)
      await request('DELETE', edit).catch(() =>
        console.warn('Could not discard the Google Play edit. Check Play Console before retrying.'),
      );
  }
}

if (import.meta.main) {
  const result = await publishInternal(process.env);
  console.log(`${result} — Scoretrackrr ${pkg.version} (${process.env.GITHUB_RUN_NUMBER})`);
}
