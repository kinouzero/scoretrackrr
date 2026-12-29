import { expect, it } from 'vitest';
import {
  apiKey,
  appId,
  container,
  entitlements,
  run,
  team,
  widgetEntitlements,
} from '../fixtures/ios-archive';

it.concurrent('stages an archive without an Apple account or provisioning updates', async () => {
  const staged = await run('ci-archive');
  expect(staged.status, staged.stderr).toBe(0);
  expect(staged.stdout).toContain('CODE_SIGN_IDENTITY=-|AD_HOC_CODE_SIGNING_ALLOWED=YES');
  expect(staged.stdout).not.toMatch(
    /allowProvisioningUpdates|authenticationKey|exportArchive|altool/,
  );
});

it.concurrent.each(['watch', 'extension'])(
  'refuses a staged archive containing an extra %s',
  async (kind) => {
    const staged = await run('ci-archive', { FIXTURE_COMPANION: kind });
    expect(staged.status).toBe(1);
    expect(staged.stderr).toMatch(/embedded watch app|unexpected embedded extension/);
    expect(staged.stdout).not.toContain('exportArchive');
  },
);

it.concurrent('rejects the obsolete cloud signing step even with API credentials', async () => {
  const signed = await run('ci-sign', {
    ...apiKey,
  });
  expect(signed.status).toBe(1);
  expect(signed.stderr).toContain('Expected check');
  expect(signed.stdout).not.toMatch(/xcodebuild|altool/);
});

it.concurrent(
  'delivers the exact signed IPA with the expected version and temporary key',
  async () => {
    const result = await run('ci-upload', {
      API_PRIVATE_KEYS_DIR: '/untrusted',
      ASC_APP_ID: '12345',
      ...apiKey,
      MOBILE_BUILD_NUMBER: '12',
    });
    expect(result.status, result.stderr).toBe(0);
    expect(result.stdout).toMatch(/verified widget[\s\S]*verified app/);
    expect(result.stdout).not.toMatch(/xcodebuild|allowProvisioningUpdates|authenticationKey/);
    expect(result.stdout).toContain(
      `xcrun|altool|--upload-package|${result.cwd}/build-ios/ci/export/App.ipa`,
    );
    expect(result.stdout).toContain(
      `--apple-id|12345|--bundle-id|${appId}|--bundle-version|12|--bundle-short-version-string|1.2.3`,
    );
    expect(result.stdout).toContain('--api-key|KEYID|--api-issuer|ISSUER');
  },
);

it.concurrent.each([
  ['missing API key file', 'ASC_KEY_PATH', ''],
  ['missing App Store ID', 'ASC_APP_ID', ''],
  ['different build', 'FIXTURE_BUILD', '2'],
  ['different app', 'FIXTURE_BUNDLE', 'another.app'],
  ['simulator platform', 'FIXTURE_PLATFORM', 'iPhoneSimulator'],
  ['another device family', 'FIXTURE_FAMILIES', '3'],
  ['no iPad support', 'FIXTURE_TABLET', '1'],
  ['embedded companion', 'FIXTURE_COMPANION', 'watch'],
  ['additional extension', 'FIXTURE_COMPANION', 'extension'],
  [
    'obsolete App Group',
    'SIGNED_ENTITLEMENTS',
    JSON.stringify({
      ...entitlements,
      'com.apple.security.application-groups': ['group.' + appId],
    }),
  ],
  [
    'debuggable app',
    'SIGNED_ENTITLEMENTS',
    JSON.stringify({ ...entitlements, 'get-task-allow': true }),
  ],
  ['Live Activities disabled', 'FIXTURE_LIVE_ACTIVITIES', 'false'],
  ['outdated Live Activities SDK', 'WIDGET_SDK', 'iphoneos26.5'],
  ['different widget build', 'WIDGET_BUILD', '2'],
  ['different widget ID', 'WIDGET_ID', appId],
  ['different extension type', 'EXTENSION_POINT', 'other-extension'],
  ['mismatched widget certificate', 'WIDGET_CERTIFICATE', 'other-leaf'],
  ['missing widget entitlements', 'WIDGET_ENTITLEMENTS', '{}'],
  [
    'debuggable widget',
    'WIDGET_ENTITLEMENTS',
    JSON.stringify({ ...widgetEntitlements, 'get-task-allow': true }),
  ],
  ['outdated SDK', 'FIXTURE_SDK', 'iphoneos26.5'],
  ['different signing team', 'FIXTURE_TEAM', 'not set'],
  ['missing iCloud capabilities', 'SIGNED_ENTITLEMENTS', '{}'],
  ['missing export declaration', 'FIXTURE_ENCRYPTION', 'missing'],
  ['string instead of boolean', 'FIXTURE_ENCRYPTION', 'string'],
])('never sends a signed IPA with %s', async (_, name, value) => {
  const result = await run('ci-upload', {
    ASC_APP_ID: '12345',
    ...apiKey,
    [name]: value,
  });
  expect(result.status).toBe(1);
  expect(result.stdout).not.toContain('altool');
});

it.concurrent.each(['iphoneos26.5', 'iphonesimulator27.0', 'iphoneos27.invalid', ''])(
  'blocks an archive with unsupported or missing SDK %s before export',
  async (sdk) => {
    const result = await run('upload', { FIXTURE_SDK: sdk });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain('iOS SDK 27 or later');
    expect(result.stdout).not.toContain('exportArchive');
  },
);

it.concurrent('accepts a newer iOS SDK for the release archive', async () => {
  const result = await run('ci-archive', { FIXTURE_SDK: 'iphoneos28.1' });
  expect(result.status, result.stderr).toBe(0);
});

it.concurrent('keeps the unsigned check independent of Apple credentials', async () => {
  const result = await run('check', { APPLE_TEAM_ID: '' });
  expect(result.status).toBe(0);
  expect(result.stdout).toContain('CODE_SIGNING_ALLOWED=NO');
  expect(result.stdout).not.toMatch(/verified|allowProvisioningUpdates|exportArchive/);
});

it.concurrent(
  'supports local Xcode account signing and an integer build without uploading',
  async () => {
    const result = await run('archive', { MOBILE_BUILD_NUMBER: '4' });
    expect(result.status).toBe(0);
    expect(result.stdout).toContain('CURRENT_PROJECT_VERSION=4|');
    expect(result.stdout).toContain('verified');
    expect(result.stdout).not.toMatch(/authenticationKey|exportArchive/);
  },
);

it.concurrent(
  'uses the team API key on both steps and keeps a retry eligible for external testing',
  async () => {
    const result = await run('upload', {
      ...apiKey,
      MOBILE_BUILD_NUMBER: '123',
    });
    expect(result.status, result.stderr).toBe(0);
    const calls = result.stdout.split('\n').filter((line) => line.startsWith('xcodebuild|'));
    expect(calls).toHaveLength(2);
    for (const call of calls) {
      expect(call).toContain(
        `-allowProvisioningUpdates|-authenticationKeyPath|${result.key}|-authenticationKeyID|KEYID|-authenticationKeyIssuerID|ISSUER`,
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
  },
);

it.concurrent.each(['0', '01', '1.0', '1.01', '1.2', '1.2.3', '1x2'])(
  'rejects invalid build %s before archiving',
  async (build) => {
    const result = await run('upload', { MOBILE_BUILD_NUMBER: build });
    expect(result.status).toBe(1);
    expect(result.stdout).not.toContain('xcodebuild');
  },
);

it.concurrent(
  'refuses incomplete API authentication instead of falling back to a local account',
  async () => {
    const result = await run('upload', { ASC_KEY_ID: 'KEYID', ASC_ISSUER_ID: 'ISSUER' });
    expect(result.status).toBe(1);
    expect(result.stdout).not.toContain('xcodebuild');
  },
);

it.concurrent.each(['missing', 'string', 'true'])(
  'blocks upload when the archived encryption declaration is %s',
  async (value) => {
    const result = await run('upload', { FIXTURE_ENCRYPTION: value });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain('ITSAppUsesNonExemptEncryption');
    expect(result.stdout).not.toContain('exportArchive');
  },
);

it.concurrent.each(Object.entries(entitlements))(
  'blocks upload when the signed %s entitlement is wrong',
  async (name, value) => {
    const result = await run('upload', {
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

it.concurrent.each(Object.keys(widgetEntitlements))(
  'blocks upload when the Live Activities extension lacks %s',
  async (name) => {
    const result = await run('upload', {
      WIDGET_ENTITLEMENTS: JSON.stringify({ ...widgetEntitlements, [name]: undefined }),
    });
    expect(result.status).toBe(1);
    expect(result.stderr).toContain(name);
    expect(result.stdout).not.toContain('exportArchive');
  },
);
