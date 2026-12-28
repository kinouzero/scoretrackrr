#!/usr/bin/env bash
# The default archive is for offline validation. Only "upload" contacts App Store Connect for distribution.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-check}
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
archive="$out/Scoretrackrr.xcarchive"
signing=()
provisioning=()
case "$mode" in
  check) signing+=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO) ;;
  archive|upload)
    if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
      echo 'Set APPLE_TEAM_ID to the 10-character Apple Developer team ID.' >&2
      exit 1
    fi
    signing+=("DEVELOPMENT_TEAM=$team" CODE_SIGN_STYLE=Automatic)
    provisioning+=(-allowProvisioningUpdates)
    if [[ -n "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ]]; then
      if [[ ! -f "${ASC_KEY_PATH:-}" || ! -r "${ASC_KEY_PATH:-}" ]]; then
        echo 'Set ASC_KEY_PATH to a readable App Store Connect key file.' >&2
        exit 1
      fi
      provisioning+=(
        -authenticationKeyPath "$ASC_KEY_PATH"
        -authenticationKeyID "${ASC_KEY_ID:?}"
        -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}"
      )
    fi
    signing+=("${provisioning[@]}")
    ;;
  *) echo 'Expected check, archive or upload.' >&2; exit 1 ;;
esac
mkdir -p "$out"
xcodebuild -quiet -project ios/App/App.xcodeproj -scheme App \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/build-ios/DerivedData" -archivePath "$archive" \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" \
  "${signing[@]}" archive
app="$archive/Products/Applications/App.app"
info="$app/Info.plist"
bundle_id=$(node -p "require('./capacitor.config.json').appId")
test "$(plutil -extract CFBundleIdentifier raw "$info")" = "$bundle_id"
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
test "$(plutil -extract CFBundleVersion raw "$info")" = "$build_number"
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$info")" = iPhoneOS
test "$(plutil -extract UIDeviceFamily.0 raw "$info")" = 1
test "$(plutil -extract UIDeviceFamily.1 raw "$info")" = 2
test -s "$app/public/index.html"
test -s "$app/public/privacy.html"
for locale in en fr; do
  for permission in NSBluetoothAlwaysUsageDescription NSCameraUsageDescription NSPhotoLibraryUsageDescription; do
    plutil -extract "$permission" raw "$info" >/dev/null
    plutil -extract "$permission" raw "$app/$locale.lproj/InfoPlist.strings" >/dev/null
  done
done
test -s "$app/PrivacyInfo.xcprivacy"
test -s "$app/Assets.car"
test -x "$app/App"
if [[ "$mode" != check ]]; then
  codesign --verify --deep --strict "$app"
  # codesign defaults to a diagnostic format. Parse XML to preserve literal dotted keys.
  codesign -d --xml --entitlements - "$app" | plutil -convert json -o - -- - | node -e '
    const { isDeepStrictEqual } = require("node:util");
    const [team, bundle] = process.argv.slice(1);
    const signed = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
    const container = ["iCloud." + bundle];
    const expected = {
      "application-identifier": team + "." + bundle,
      "com.apple.developer.team-identifier": team,
      "com.apple.developer.icloud-container-identifiers": container,
      "com.apple.developer.ubiquity-container-identifiers": container,
      "com.apple.developer.icloud-services": ["CloudDocuments"],
    };
    for (const [key, value] of Object.entries(expected)) {
      if (!isDeepStrictEqual(signed[key], value)) {
        console.error("Missing or unexpected signed entitlement: " + key);
        process.exit(1);
      }
    }
  ' "$team" "$bundle_id"
fi
printf 'Verified %s archive %s (%s) at %s\n' "$mode" "$version" "$build_number" "$archive"
if [[ "$mode" == upload ]]; then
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
fi
