import { generateKeyPairSync } from 'node:crypto';
import { closeSync, existsSync, fstatSync, openSync, readFileSync, statSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { expect, it, vi } from 'vitest';
import pkg from '../../package.json' with { type: 'json' };
import { uploadIos } from '../../scripts/upload-ios.mjs';

const { privateKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const release = {
  GITHUB_EVENT_NAME: 'push',
  GITHUB_REF: `refs/tags/v${pkg.version}`,
  APPLE_TEAM_ID: 'TESTTEAM01',
  ASC_KEY_ID: 'TESTKEY001',
  ASC_ISSUER_ID: 'ed5ec198-40c5-462c-93a4-2651bbbe6093',
  ASC_PRIVATE_KEY: privateKey.export({ format: 'pem', type: 'pkcs8' }).toString(),
  MOBILE_BUILD_NUMBER: '123',
  PATH: '/usr/bin:/bin',
  DEVELOPER_DIR: '/Applications/Xcode.app/Contents/Developer',
  GITHUB_TOKEN: 'unrelated-secret',
  ASC_KEY_PATH: '/untrusted/key.p8',
};

it('gives ci-upload a private, short-lived key file and no other CI secrets', () => {
  let keyPath = '';
  uploadIos(
    release,
    (command, args, { cwd, env, stdio }) => {
      expect([command, ...args]).toEqual(['bash', 'scripts/build-ios.sh', 'ci-upload']);
      expect(stdio[0]).toBe('ignore');
      expect(cwd).toBe(resolve('.'));
      expect(env).toMatchObject({
        PATH: release.PATH,
        DEVELOPER_DIR: release.DEVELOPER_DIR,
        APPLE_TEAM_ID: release.APPLE_TEAM_ID,
        ASC_KEY_ID: release.ASC_KEY_ID,
        ASC_ISSUER_ID: release.ASC_ISSUER_ID,
        MOBILE_BUILD_NUMBER: release.MOBILE_BUILD_NUMBER,
      });
      expect(env).not.toHaveProperty('ASC_PRIVATE_KEY');
      expect(env).not.toHaveProperty('GITHUB_TOKEN');
      keyPath = env.ASC_KEY_PATH ?? '';
      expect(keyPath).not.toBe(release.ASC_KEY_PATH);
      expect(keyPath).toMatch(/\.p8$/);
      expect(statSync(dirname(keyPath)).mode & 0o777).toBe(0o700);
      const fd = openSync(keyPath, 'r');
      try {
        expect(fstatSync(fd).mode & 0o777).toBe(0o600);
        expect(readFileSync(fd, 'utf8')).toBe(release.ASC_PRIVATE_KEY.trim());
      } finally {
        closeSync(fd);
      }
    },
    'ci-upload',
  );
  expect(keyPath).not.toBe('');
  expect(existsSync(dirname(keyPath))).toBe(false);
});

it('uploads a TestFlight tag only with the exact requested build', () => {
  const run = vi.fn();
  const tagged = { ...release, GITHUB_REF: release.GITHUB_REF + '-testflight.123' };
  expect(() => uploadIos({ ...tagged, MOBILE_BUILD_NUMBER: '124' }, run)).toThrow(/tag/);
  expect(run).not.toHaveBeenCalled();
  uploadIos(tagged, run);
  expect(run).toHaveBeenCalledOnce();
});

it.each(['ci-sign', 'upload', ''])(
  'rejects the release phase "%s" before using credentials',
  (phase) => {
    const run = vi.fn();
    expect(() => uploadIos({ ...release, ASC_PRIVATE_KEY: '' }, run, phase)).toThrow(/phase/);
    expect(run).not.toHaveBeenCalled();
  },
);

it('removes the key and its directory even when the upload fails', () => {
  let keyPath = '';
  expect(() =>
    uploadIos({ ...release, MOBILE_BUILD_NUMBER: '1' }, (_command, _args, { env }) => {
      expect(env.MOBILE_BUILD_NUMBER).toBe('1');
      keyPath = env.ASC_KEY_PATH ?? '';
      expect(existsSync(keyPath)).toBe(true);
      throw new Error('simulated upload failure');
    }),
  ).toThrow('simulated upload failure');
  expect(existsSync(dirname(keyPath))).toBe(false);
});

it.each([
  ['GITHUB_EVENT_NAME', 'workflow_dispatch'],
  ['GITHUB_REF', 'refs/heads/master'],
  ['GITHUB_REF', 'refs/tags/v999.999.999'],
  ['APPLE_TEAM_ID', ''],
  ['APPLE_TEAM_ID', 'testteam01'],
  ['APPLE_TEAM_ID', 'TESTTEAM001'],
  ['MOBILE_BUILD_NUMBER', ''],
  ['MOBILE_BUILD_NUMBER', '0'],
  ['MOBILE_BUILD_NUMBER', '01'],
  ['MOBILE_BUILD_NUMBER', '-1'],
  ['MOBILE_BUILD_NUMBER', '123.2'],
  ['ASC_PRIVATE_KEY', ''],
])('rejects invalid %s (%s) before starting a command', (name, value) => {
  const run = vi.fn();
  expect(() => uploadIos({ ...release, [name]: value }, run)).toThrow();
  expect(run).not.toHaveBeenCalled();
});
