#!/usr/bin/env bash
# The default archive is for offline validation. Only upload and ci-upload deliver a build.
set -euo pipefail
mode=${1:-check}
if [[ "$mode" == ci-upload ]]; then
  # Only altool needs the API credentials. Keep them out of IPA verification tools.
  unset ASC_PRIVATE_KEY API_PRIVATE_KEYS_DIR
  export -n ASC_KEY_PATH ASC_KEY_ID ASC_ISSUER_ID ASC_APP_ID
fi
cd "$(dirname "$0")/.."
build_number=${MOBILE_BUILD_NUMBER:-1}
team=${APPLE_TEAM_ID:-}
if [[ ! "$build_number" =~ ^[1-9][0-9]*$ ]]; then
  echo 'Set MOBILE_BUILD_NUMBER to a positive integer.' >&2
  exit 1
fi
version=$(node -p "require('./package.json').version")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
out="$PWD/build-ios/$mode"
signing=()
provisioning=()
require_api_key() {
  if [[ ! -f "${ASC_KEY_PATH:-}" || ! -r "${ASC_KEY_PATH:-}" ]]; then
    echo 'Set ASC_KEY_PATH to a readable App Store Connect key file.' >&2
    exit 1
  fi
  : "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"
}
case "$mode" in
  check) signing+=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO) ;;
  archive|upload|ci-archive|ci-upload)
    if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
      echo 'Set APPLE_TEAM_ID to the 10-character Apple Developer team ID.' >&2
      exit 1
    fi
    if [[ "$mode" == ci-* ]]; then out="$PWD/build-ios/ci"; fi
    if [[ "$mode" == ci-upload ]]; then
      require_api_key
      : "${ASC_APP_ID:?}"
    elif [[ "$mode" == ci-archive ]]; then
      # Preserve capabilities without requesting a development identity on a fresh runner.
      # Only the subsequent App Store export can produce the distributable signature.
      signing+=("DEVELOPMENT_TEAM=$team" CODE_SIGN_STYLE=Automatic)
      signing+=(CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES)
    else
      signing+=("DEVELOPMENT_TEAM=$team" CODE_SIGN_STYLE=Automatic)
      provisioning+=(-allowProvisioningUpdates)
      if [[ -n "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ]]; then
        require_api_key
        provisioning+=(
          -authenticationKeyPath "$ASC_KEY_PATH"
          -authenticationKeyID "$ASC_KEY_ID"
          -authenticationKeyIssuerID "$ASC_ISSUER_ID"
        )
      fi
      signing+=("${provisioning[@]}")
    fi
    ;;
  *) echo 'Expected check, archive, upload, ci-archive or ci-upload.' >&2; exit 1 ;;
esac
archive="$out/Scoretrackrr.xcarchive"
app="$archive/Products/Applications/App.app"
case "$mode" in
  ci-upload)
    packages=("$out/export/"*.ipa)
    if [[ ${#packages[@]} != 1 || ! -s "${packages[0]}" ]]; then
      echo 'Expected exactly one signed App Store IPA.' >&2
      exit 1
    fi
    ipa=${packages[0]}
    unpacked=$(mktemp -d "$out/verify.XXXXXX")
    trap 'rm -rf "$unpacked"' EXIT
    ditto -x -k "$ipa" "$unpacked"
    apps=("$unpacked/Payload/"*.app)
    if [[ ${#apps[@]} != 1 || ! -d "${apps[0]}" ]]; then
      echo 'Expected exactly one app in the signed IPA.' >&2
      exit 1
    fi
    app=${apps[0]}
    ;;
  *)
    if [[ ! -s dist/native/scoretrackrr.js ]]; then
      echo 'Missing scoring engine. Run pnpm build before archiving.' >&2
      exit 1
    fi
    mkdir -p "$out"
    printf 'Archiving Scoretrackrr %s (%s) for iOS [%s]\n' "$version" "$build_number" "$mode"
    xcodebuild -quiet -project ios/App/App.xcodeproj -scheme App \
      -configuration Release -destination 'generic/platform=iOS' \
      -derivedDataPath "$PWD/build-ios/DerivedData" -archivePath "$archive" \
      MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" \
      "${signing[@]}" archive
    ;;
esac
printf 'Checking %s and its bundled resources\n' "$app"
bundle_id=$(node -p "require('./package.json').appId")
widget="$app/PlugIns/ResumeWidget.appex"
if [[ -L "$app" || -e "$app/Watch" || -L "$app/Watch" ]]; then
  echo 'Expected an iPhone and iPad app with no embedded watch app.' >&2
  exit 1
fi
extensions=("$app/PlugIns/"*.appex)
if [[ ${#extensions[@]} != 1 || "${extensions[0]}" != "$widget" || -L "$app/PlugIns" || -L "$widget" || ! -x "$widget/ResumeWidget" ]]; then
  echo 'Missing Live Activities executable or unexpected embedded extension.' >&2
  exit 1
fi
check_bundle() {
  local info="$1/Info.plist" sdk
  test "$(plutil -extract CFBundleIdentifier raw "$info")" = "$2"
  test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
  test "$(plutil -extract CFBundleVersion raw "$info")" = "$build_number"
  test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$info")" = iPhoneOS
  test "$(plutil -extract UIDeviceFamily raw -expect array "$info")" = 2
  test "$(plutil -extract UIDeviceFamily.0 raw "$info")" = 1
  test "$(plutil -extract UIDeviceFamily.1 raw "$info")" = 2
  if ! sdk=$(plutil -extract DTSDKName raw "$info") ||
    [[ ! "$sdk" =~ ^iphoneos([1-9][0-9]*)(\.[0-9]+)*$ ]] || (( BASH_REMATCH[1] < 27 )); then
    echo "Expected $2 built with iOS SDK 27 or later. Found DTSDKName='$sdk'." >&2
    exit 1
  fi
  printf 'Verified build SDK %s for %s\n' "$sdk" "$2"
}
check_bundle "$widget" "$bundle_id.widget"
test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$widget/Info.plist")" = com.apple.widgetkit-extension
check_bundle "$app" "$bundle_id"
info="$app/Info.plist"
test "$(plutil -extract NSSupportsLiveActivities raw -expect bool "$info")" = true
if ! non_exempt=$(plutil -extract ITSAppUsesNonExemptEncryption raw -expect bool "$info") || [[ "$non_exempt" != false ]]; then
  echo 'The archived Info.plist must declare ITSAppUsesNonExemptEncryption as the boolean false.' >&2
  exit 1
fi
test -s "$app/scoretrackrr.js"
test -s "$app/granboard-app.txt"
test ! -e "$app/public"
for locale in en fr; do
  test -s "$app/$locale.lproj/Localizable.strings"
  for permission in NSBluetoothAlwaysUsageDescription NSCameraUsageDescription NSPhotoLibraryUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription; do
    plutil -extract "$permission" raw "$info" >/dev/null
    plutil -extract "$permission" raw "$app/$locale.lproj/InfoPlist.strings" >/dev/null
  done
done
test -s "$app/PrivacyInfo.xcprivacy"
test -s "$app/Assets.car"
test -x "$app/App"
check_signature() {
  local target=$1 identifier=$2
  codesign --verify --deep --strict "$target"
  if [[ "$mode" == ci-upload ]]; then
    # An ad hoc signature has no certified team, even if its entitlements list one.
    if ! codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$team\"" "$target"; then
      echo 'The IPA is missing the expected signing team.' >&2
      exit 1
    fi
    codesign -d --extract-certificates="$unpacked/$identifier-" "$target"
  fi
  # codesign defaults to a diagnostic format. Parse XML to preserve literal dotted keys.
  codesign -d --xml --entitlements - "$target" | plutil -convert json -o - -- - | node -e '
    const { isDeepStrictEqual } = require("node:util");
    const [team, bundle, identifier, mode] = process.argv.slice(1);
    const signed = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
    const container = ["iCloud." + bundle];
    const expected = {
      "application-identifier": team + "." + identifier,
      "com.apple.developer.team-identifier": team,
    };
    if (signed["com.apple.security.application-groups"] !== undefined) {
      console.error("Unexpected App Group entitlement for " + identifier);
      process.exit(1);
    }
    if (identifier === bundle) Object.assign(expected, {
      "com.apple.developer.icloud-container-identifiers": container,
      "com.apple.developer.ubiquity-container-identifiers": container,
      "com.apple.developer.icloud-services": ["CloudDocuments"],
    });
    if (mode === "ci-upload" && signed["get-task-allow"] === true) {
      console.error("Unexpected debug entitlement for " + identifier);
      process.exit(1);
    }
    for (const [key, value] of Object.entries(expected)) {
      if (!isDeepStrictEqual(signed[key], value)) {
        console.error("Missing or unexpected signed entitlement for " + identifier + ": " + key);
        process.exit(1);
      }
    }
  ' "$team" "$bundle_id" "$identifier" "$mode"
}
if [[ "$mode" == archive || "$mode" == upload || "$mode" == ci-upload ]]; then
  printf 'Checking app and Live Activities signatures and iCloud entitlements\n'
  check_signature "$widget" "$bundle_id.widget"
  check_signature "$app" "$bundle_id"
  if [[ "$mode" == ci-upload ]] && ! cmp -s "$unpacked/$bundle_id.widget-0" "$unpacked/$bundle_id-0"; then
    echo 'The app and Live Activities extension must have the same signing certificate.' >&2
    exit 1
  fi
fi
printf 'Verified Scoretrackrr %s (%s) [%s]\n' "$version" "$build_number" "$mode"
if [[ "$mode" == upload ]]; then
  printf 'Signing for App Store Connect [upload]\n'
  options="$out/ExportOptions.plist"
  plutil -create xml1 "$options"
  plutil -insert teamID -string "$team" "$options"
  plutil -insert method -string app-store-connect "$options"
  plutil -insert destination -string upload "$options"
  plutil -insert signingStyle -string automatic "$options"
  plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
  plutil -insert testFlightInternalTestingOnly -bool NO "$options"
  # The Apple rsync client used by Xcode needs its matching helper on PATH.
  PATH="/usr/bin:$PATH" xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" \
    -exportOptionsPlist "$options" "${provisioning[@]}"
elif [[ "$mode" == ci-upload ]]; then
  printf 'Uploading the verified App Store IPA\n'
  key_directory=$(dirname "$ASC_KEY_PATH")
  API_PRIVATE_KEYS_DIR="$key_directory" xcrun altool --upload-package "$ipa" --platform ios \
    --apple-id "$ASC_APP_ID" --bundle-id "$bundle_id" \
    --bundle-version "$build_number" --bundle-short-version-string "$version" \
    --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID"
fi
