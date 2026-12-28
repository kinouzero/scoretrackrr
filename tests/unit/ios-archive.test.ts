import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { afterEach, beforeEach, expect, it } from 'vitest';

const team = 'TESTTEAM01';
const appId = 'app.scoretrackrr.mobile';
const container = ['iCloud.' + appId];
const entitlements = {
  'application-identifier': team + '.' + appId,
  'com.apple.developer.team-identifier': team,
  'com.apple.developer.icloud-container-identifiers': container,
  'com.apple.developer.ubiquity-container-identifiers': container,
  'com.apple.developer.icloud-services': ['CloudDocuments'],
};

// Shell functions also intercept export, where the script puts /usr/bin first on PATH.
const fakeTools = `
  xcodebuild() {
    local IFS='|'
    echo "xcodebuild|$*"
  }
  codesign() {
    case "$1" in
      --verify) echo verified ;;
      -d)
        [[ " $* " == *" --xml "* ]] || return 1
        echo "$SIGNED_ENTITLEMENTS" ;;
      *) return 1 ;;
    esac
  }
  plutil() {
    case "$1" in
      -extract)
        case "$2" in
          CFBundleIdentifier) echo "${appId}" ;;
          CFBundleVersion) echo "$FIXTURE_BUILD" ;;
          CFBundleShortVersionString) echo 1.2.3 ;;
          CFBundleSupportedPlatforms.0) echo iPhoneOS ;;
          UIDeviceFamily.0) echo 1 ;;
          UIDeviceFamily.1) echo 2 ;;
          NS*UsageDescription) echo allowed ;;
          *) return 1 ;;
        esac ;;
      -convert) cat ;;
      -create) : ;;
      -insert) echo "$2 $3 $4" ;;
      *) return 1 ;;
    esac
  }
  source "$0"
`;

let cwd: string;
let key: string;

beforeEach(() => {
  cwd = mkdtempSync(join(tmpdir(), 'scoretrackrr-ios-'));
  mkdirSync(join(cwd, 'scripts'));
  copyFileSync('scripts/build-ios.sh', join(cwd, 'scripts/build-ios.sh'));
  writeFileSync(join(cwd, 'package.json'), JSON.stringify({ version: '1.2.3' }));
  writeFileSync(join(cwd, 'capacitor.config.json'), JSON.stringify({ appId }));
  key = join(cwd, 'fake key.p8');
  writeFileSync(key, 'fixture');
});

afterEach(() => rmSync(cwd, { recursive: true, force: true }));

function run(mode: 'check' | 'archive' | 'upload', overrides: Record<string, string> = {}) {
  const app = join(cwd, 'build-ios', mode, 'Scoretrackrr.xcarchive/Products/Applications/App.app');
  for (const file of [
    'App',
    'Assets.car',
    'PrivacyInfo.xcprivacy',
    'public/index.html',
    'public/privacy.html',
  ]) {
    const path = join(app, file);
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, 'fixture', { mode: 0o755 });
  }
  return spawnSync('bash', ['-c', fakeTools, join(cwd, 'scripts/build-ios.sh'), mode], {
    cwd,
    encoding: 'utf8',
    env: {
      PATH: process.env.PATH,
      DEVELOPER_DIR: cwd,
      APPLE_TEAM_ID: team,
      FIXTURE_BUILD: overrides.MOBILE_BUILD_NUMBER ?? '1',
      SIGNED_ENTITLEMENTS: JSON.stringify(entitlements),
      ...overrides,
    },
  });
}

it('keeps the unsigned check independent of Apple credentials', () => {
  const result = run('check', { APPLE_TEAM_ID: '' });
  expect(result.status).toBe(0);
  expect(result.stdout).toContain('CODE_SIGNING_ALLOWED=NO');
  expect(result.stdout).not.toMatch(/verified|allowProvisioningUpdates|exportArchive/);
});

it('supports local Xcode account signing and an integer build without uploading', () => {
  const result = run('archive', { MOBILE_BUILD_NUMBER: '4' });
  expect(result.status).toBe(0);
  expect(result.stdout).toContain('CURRENT_PROJECT_VERSION=4|');
  expect(result.stdout).toContain('verified');
  expect(result.stdout).not.toMatch(/authenticationKey|exportArchive/);
});

it('uses the team API key on both steps and keeps a retry eligible for external testing', () => {
  const result = run('upload', {
    ASC_KEY_PATH: key,
    ASC_KEY_ID: 'KEYID',
    ASC_ISSUER_ID: 'ISSUER',
    MOBILE_BUILD_NUMBER: '123',
  });
  expect(result.status, result.stderr).toBe(0);
  const calls = result.stdout.split('\n').filter((line) => line.startsWith('xcodebuild|'));
  expect(calls).toHaveLength(2);
  for (const call of calls) {
    expect(call).toContain(
      `-allowProvisioningUpdates|-authenticationKeyPath|${key}|-authenticationKeyID|KEYID|-authenticationKeyIssuerID|ISSUER`,
    );
  }
  expect(calls[0]).toContain(
    `CURRENT_PROJECT_VERSION=123|DEVELOPMENT_TEAM=${team}|CODE_SIGN_STYLE=Automatic`,
  );
  expect(calls[1]).toContain('-exportArchive|');
  expect(result.stdout).toContain('method -string app-store-connect');
  expect(result.stdout).toContain('destination -string upload');
  expect(result.stdout).toContain('signingStyle -string automatic');
  expect(result.stdout).toContain('manageAppVersionAndBuildNumber -bool NO');
  expect(result.stdout).toContain('testFlightInternalTestingOnly -bool NO');
});

it.each(['0', '01', '1.0', '1.01', '1.2', '1.2.3', '1x2'])(
  'rejects invalid build %s before archiving',
  (build) => {
    const result = run('upload', { MOBILE_BUILD_NUMBER: build });
    expect(result.status).toBe(1);
    expect(result.stdout).not.toContain('xcodebuild');
  },
);

it('refuses incomplete API authentication instead of falling back to a local account', () => {
  const result = run('upload', { ASC_KEY_ID: 'KEYID', ASC_ISSUER_ID: 'ISSUER' });
  expect(result.status).toBe(1);
  expect(result.stdout).not.toContain('xcodebuild');
});

it.each(Object.entries(entitlements))(
  'blocks upload when the signed %s entitlement is wrong',
  (name, value) => {
    const result = run('upload', {
      SIGNED_ENTITLEMENTS: JSON.stringify({
        ...entitlements,
        [name]: Array.isArray(value) ? [...value, 'unexpected'] : value + '.unexpected',
        unrelated: [...container, 'CloudDocuments'],
      }),
    });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain(name);
    expect(result.stdout).not.toContain('exportArchive');
  },
);
