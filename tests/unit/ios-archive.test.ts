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
  xcrun() {
    local IFS='|'
    echo "xcrun|$*"
    [[ "$1" == altool && "$API_PRIVATE_KEYS_DIR" == "$PWD" ]]
  }
  ditto() {
    [[ "$1" == -x && "$2" == -k && "$3" == "$PWD/build-ios/ci/export/App.ipa" ]] || return 1
    if env | grep -Eq '^(ASC_|API_PRIVATE_KEYS_DIR=)'; then
      echo 'Unexpected API credentials while unpacking the IPA.' >&2
      return 1
    fi
    mkdir -p "$4/Payload"
    cp -R "$PWD/Payload/App.app" "$4/Payload"
  }
  codesign() {
    case "$1" in
      --verify)
        if [[ "$2" != --deep ]]; then
          [[ "$3" == "-R=anchor apple generic and certificate leaf[subject.OU] = \\"$FIXTURE_TEAM\\"" ]] || return 1
        fi
        echo verified ;;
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
          ITSAppUsesNonExemptEncryption)
            [[ "$*" == *"/Scoretrackrr.xcarchive/Products/Applications/App.app/Info.plist" ||
               "$*" == *"/Payload/App.app/Info.plist" ]] || return 1
            case "$FIXTURE_ENCRYPTION" in
              missing) return 1 ;;
              string)
                [[ "$4" == -expect && "$5" == bool ]] && return 1
                echo false ;;
              *) echo "$FIXTURE_ENCRYPTION" ;;
            esac ;;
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

function run(
  mode: 'check' | 'archive' | 'upload' | 'ci-archive' | 'ci-sign' | 'ci-upload',
  overrides: Record<string, string> = {},
) {
  const out = join(cwd, 'build-ios', mode.startsWith('ci-') ? 'ci' : mode);
  const app =
    mode === 'ci-upload'
      ? join(cwd, 'Payload/App.app')
      : join(out, 'Scoretrackrr.xcarchive/Products/Applications/App.app');
  if (mode === 'ci-upload') {
    mkdirSync(join(out, 'export'), { recursive: true });
    writeFileSync(join(out, 'export/App.ipa'), 'fixture');
  }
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
      FIXTURE_TEAM: team,
      FIXTURE_BUILD: overrides.MOBILE_BUILD_NUMBER ?? '1',
      FIXTURE_ENCRYPTION: 'false',
      SIGNED_ENTITLEMENTS: JSON.stringify(entitlements),
      ...overrides,
    },
  });
}

it('stages an archive without an Apple account or provisioning updates', () => {
  const staged = run('ci-archive');
  expect(staged.status, staged.stderr).toBe(0);
  expect(staged.stdout).toContain('CODE_SIGN_IDENTITY=-|AD_HOC_CODE_SIGNING_ALLOWED=YES');
  expect(staged.stdout).not.toMatch(
    /allowProvisioningUpdates|authenticationKey|exportArchive|altool/,
  );
});

it('rejects the obsolete cloud signing step even with API credentials', () => {
  const signed = run('ci-sign', {
    ASC_KEY_PATH: key,
    ASC_KEY_ID: 'KEYID',
    ASC_ISSUER_ID: 'ISSUER',
  });
  expect(signed.status).toBe(1);
  expect(signed.stderr).toContain('Expected check');
  expect(signed.stdout).not.toMatch(/xcodebuild|altool/);
});

it('delivers the exact signed IPA with the expected version and temporary key', () => {
  const result = run('ci-upload', {
    API_PRIVATE_KEYS_DIR: '/untrusted',
    ASC_APP_ID: '12345',
    ASC_KEY_PATH: key,
    ASC_KEY_ID: 'KEYID',
    ASC_ISSUER_ID: 'ISSUER',
    MOBILE_BUILD_NUMBER: '12',
  });
  expect(result.status, result.stderr).toBe(0);
  expect(result.stdout).toContain('verified');
  expect(result.stdout).not.toMatch(/xcodebuild|allowProvisioningUpdates|authenticationKey/);
  expect(result.stdout).toContain(
    `xcrun|altool|--upload-package|${cwd}/build-ios/ci/export/App.ipa`,
  );
  expect(result.stdout).toContain(
    `--apple-id|12345|--bundle-id|${appId}|--bundle-version|12|--bundle-short-version-string|1.2.3`,
  );
  expect(result.stdout).toContain('--api-key|KEYID|--api-issuer|ISSUER');
});

it.each([
  ['missing API key file', 'ASC_KEY_PATH', ''],
  ['missing App Store ID', 'ASC_APP_ID', ''],
  ['different build', 'FIXTURE_BUILD', '2'],
  ['different signing team', 'FIXTURE_TEAM', 'not set'],
  ['missing iCloud capabilities', 'SIGNED_ENTITLEMENTS', '{}'],
  ['missing export declaration', 'FIXTURE_ENCRYPTION', 'missing'],
  ['string instead of boolean', 'FIXTURE_ENCRYPTION', 'string'],
])('never sends a signed IPA with %s', (_, name, value) => {
  const result = run('ci-upload', {
    ASC_APP_ID: '12345',
    ASC_KEY_PATH: key,
    ASC_KEY_ID: 'KEYID',
    ASC_ISSUER_ID: 'ISSUER',
    [name]: value,
  });
  expect(result.status).toBe(1);
  expect(result.stdout).not.toContain('altool');
});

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

it.each(['missing', 'string', 'true'])(
  'blocks upload when the archived encryption declaration is %s',
  (value) => {
    const result = run('upload', { FIXTURE_ENCRYPTION: value });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain('ITSAppUsesNonExemptEncryption');
    expect(result.stdout).not.toContain('exportArchive');
  },
);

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
