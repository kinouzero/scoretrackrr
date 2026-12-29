import { execFile } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

export const team = 'TESTTEAM01';
export const appId = 'xyz.scoretrackrr.kinou';
export const container = ['iCloud.' + appId];
export const widgetEntitlements = {
  'application-identifier': team + '.' + appId + '.widget',
  'com.apple.developer.team-identifier': team,
};
export const entitlements = {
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
    local target=app
    [[ "$*" != *"ResumeWidget.appex" ]] || target=widget
    case "$1" in
      --verify)
        if [[ "$2" != --deep ]]; then
          [[ "$3" == "-R=anchor apple generic and certificate leaf[subject.OU] = \\"$FIXTURE_TEAM\\"" ]] || return 1
        fi
        echo "verified $target" ;;
      -d)
        if [[ "$2" == --extract-certificates=* ]]; then
          local prefix=\${2#*=}
          case "$target" in
            widget) echo "$WIDGET_CERTIFICATE" ;;
            app) echo "leaf" ;;
          esac > "$prefix"0
          return
        fi
        [[ " $* " == *" --xml "* ]] || return 1
        case "$target" in
          widget) echo "$WIDGET_ENTITLEMENTS" ;;
          app) echo "$SIGNED_ENTITLEMENTS" ;;
        esac ;;
      *) return 1 ;;
    esac
  }
  plutil() {
    case "$1" in
      -extract)
        if [[ "$*" == *"ResumeWidget.appex/Info.plist" ]]; then
          case "$2" in
            CFBundleIdentifier) echo "$WIDGET_ID"; return ;;
            CFBundleVersion) echo "$WIDGET_BUILD"; return ;;
            DTSDKName) echo "$WIDGET_SDK"; return ;;
            NSExtension.NSExtensionPointIdentifier) echo "$EXTENSION_POINT"; return ;;
          esac
        fi
        case "$2" in
          CFBundleIdentifier) echo "$FIXTURE_BUNDLE" ;;
          CFBundleVersion) echo "$FIXTURE_BUILD" ;;
          CFBundleShortVersionString) echo 1.2.3 ;;
          CFBundleSupportedPlatforms.0) echo "$FIXTURE_PLATFORM" ;;
          DTSDKName) [[ -n "$FIXTURE_SDK" ]] || return 1; echo "$FIXTURE_SDK" ;;
          UIDeviceFamily) echo "$FIXTURE_FAMILIES" ;;
          UIDeviceFamily.0) echo 1 ;;
          UIDeviceFamily.1) echo "$FIXTURE_TABLET" ;;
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
          NSSupportsLiveActivities) echo "$FIXTURE_LIVE_ACTIVITIES" ;;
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

const keyFile = 'fake key.p8';
export const apiKey = { ASC_KEY_PATH: keyFile, ASC_KEY_ID: 'KEYID', ASC_ISSUER_ID: 'ISSUER' };

function prepare(cwd: string) {
  mkdirSync(join(cwd, 'scripts'));
  copyFileSync('scripts/build-ios.sh', join(cwd, 'scripts/build-ios.sh'));
  writeFileSync(join(cwd, 'package.json'), JSON.stringify({ version: '1.2.3', appId }));
  mkdirSync(join(cwd, 'dist/native'), { recursive: true });
  mkdirSync(join(cwd, 'ios/App/App'), { recursive: true });
  writeFileSync(join(cwd, 'dist/native/scoretrackrr.js'), 'fixture');
  writeFileSync(join(cwd, keyFile), 'fixture');
}

// Each case has a private working directory, including its fake signing key.
// Async child processes can overlap within Vitest's concurrency limit.
export async function run(
  mode: 'check' | 'archive' | 'upload' | 'ci-archive' | 'ci-sign' | 'ci-upload',
  overrides: Record<string, string> = {},
) {
  const cwd = mkdtempSync(join(tmpdir(), 'scoretrackrr-ios-'));
  try {
    prepare(cwd);
    const key = join(cwd, keyFile);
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
      'scoretrackrr.js',
      'granboard-app.txt',
      'PlugIns/ResumeWidget.appex/ResumeWidget',
      'en.lproj/Localizable.strings',
      'fr.lproj/Localizable.strings',
    ]) {
      const path = join(app, file);
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(path, 'fixture', { mode: 0o755 });
    }
    if (overrides.FIXTURE_COMPANION === 'watch') {
      mkdirSync(join(app, 'Watch/Legacy.app'), { recursive: true });
    }
    if (overrides.FIXTURE_COMPANION === 'extension') {
      mkdirSync(join(app, 'PlugIns/Legacy.appex'), { recursive: true });
    }
    const env = {
      PATH: process.env.PATH,
      DEVELOPER_DIR: cwd,
      APPLE_TEAM_ID: team,
      FIXTURE_TEAM: team,
      FIXTURE_BUILD: overrides.MOBILE_BUILD_NUMBER ?? '1',
      FIXTURE_ENCRYPTION: 'false',
      FIXTURE_SDK: 'iphoneos27.0',
      SIGNED_ENTITLEMENTS: JSON.stringify(entitlements),
      FIXTURE_BUNDLE: appId,
      FIXTURE_PLATFORM: 'iPhoneOS',
      FIXTURE_FAMILIES: '2',
      FIXTURE_TABLET: '2',
      FIXTURE_LIVE_ACTIVITIES: 'true',
      WIDGET_SDK: 'iphoneos27.0',
      WIDGET_ENTITLEMENTS: JSON.stringify(widgetEntitlements),
      WIDGET_ID: appId + '.widget',
      WIDGET_BUILD: overrides.MOBILE_BUILD_NUMBER ?? '1',
      WIDGET_CERTIFICATE: 'leaf',
      EXTENSION_POINT: 'com.apple.widgetkit-extension',
      ...overrides,
      ASC_KEY_PATH: overrides.ASC_KEY_PATH
        ? join(cwd, overrides.ASC_KEY_PATH)
        : overrides.ASC_KEY_PATH,
    };
    const args = ['-c', fakeTools, join(cwd, 'scripts/build-ios.sh'), mode];
    const result = await new Promise<{ status: number; stdout: string; stderr: string }>(
      (resolve, reject) => {
        execFile('bash', args, { cwd, encoding: 'utf8', env }, (error, stdout, stderr) => {
          if (!error) resolve({ status: 0, stdout, stderr });
          else if (typeof error.code === 'number') resolve({ status: error.code, stdout, stderr });
          else reject(error);
        });
      },
    );
    return { ...result, cwd, key };
  } finally {
    rmSync(cwd, { recursive: true, force: true });
  }
}
