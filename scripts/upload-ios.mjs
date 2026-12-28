import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import pkg from '../package.json' with { type: 'json' };
import { appleCredentials } from './app-store-connect.mjs';

/**
 * @param {NodeJS.ProcessEnv} env
 * @param {(command: string, args: string[], options: {cwd: string, env: NodeJS.ProcessEnv, stdio: 'inherit'}) => void} run
 */
export function uploadIos(env, run = execFileSync) {
  if (
    env.GITHUB_EVENT_NAME !== 'push' ||
    env.GITHUB_REF !== `refs/tags/v${pkg.version}` ||
    !/^\d+\.\d+\.\d+$/.test(pkg.version)
  ) {
    throw new Error('iOS upload requires a pushed stable tag matching package.json.');
  }
  if (!/^[A-Z0-9]{10}$/.test(env.APPLE_TEAM_ID ?? '')) {
    throw new Error('Set APPLE_TEAM_ID to the 10-character Apple Developer team ID.');
  }
  if (!/^[1-9]\d*$/.test(env.MOBILE_BUILD_NUMBER ?? '')) {
    throw new Error('Set MOBILE_BUILD_NUMBER to a positive integer without leading zeros.');
  }

  const { keyId, issuerId, privateKey } = appleCredentials(env);
  const directory = mkdtempSync(join(tmpdir(), 'scoretrackrr-asc-'));
  try {
    const keyPath = join(directory, `AuthKey_${keyId}.p8`);
    writeFileSync(keyPath, privateKey, { flag: 'wx', mode: 0o600 });

    // Keep the PEM and all unrelated CI credentials out of Bash, Xcode and build phases.
    const { PATH, HOME, USER, LOGNAME, TMPDIR, LANG, LC_ALL, DEVELOPER_DIR } = env;
    run('bash', ['scripts/build-ios.sh', 'upload'], {
      cwd: resolve(import.meta.dirname, '..'),
      stdio: 'inherit',
      env: {
        PATH,
        HOME,
        USER,
        LOGNAME,
        TMPDIR,
        LANG,
        LC_ALL,
        DEVELOPER_DIR,
        ASC_KEY_PATH: keyPath,
        ASC_KEY_ID: keyId,
        ASC_ISSUER_ID: issuerId,
        APPLE_TEAM_ID: env.APPLE_TEAM_ID,
        MOBILE_BUILD_NUMBER: env.MOBILE_BUILD_NUMBER,
      },
    });
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}

if (import.meta.main) {
  try {
    uploadIos(process.env);
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'iOS upload failed.');
    process.exitCode = 1;
  }
}
