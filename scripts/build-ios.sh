#!/usr/bin/env bash
# The default archive is for offline validation. Only "upload" contacts App Store Connect for distribution.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-check}
version=$(node -p "require('./package.json').version")
build_number=${MOBILE_BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}
team=${APPLE_TEAM_ID:-}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build_number" =~ ^[1-9][0-9]*$ ]] || exit 1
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
    if [[ -n "${ASC_KEY_PATH:-}" ]]; then
      test -r "$ASC_KEY_PATH"
      provisioning+=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "${ASC_KEY_ID:?}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}")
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
test "$(plutil -extract CFBundleIdentifier raw "$info")" = "$(node -p "require('./capacitor.config.json').appId")"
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
  entitlements=$(codesign -d --entitlements - "$app" 2>/dev/null)
  grep -Fq 'iCloud.app.scoretrackrr.mobile' <<< "$entitlements"
  grep -Fq 'CloudDocuments' <<< "$entitlements"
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
  # The Apple rsync client used by Xcode needs its matching helper on PATH.
  PATH="/usr/bin:$PATH" xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" \
    -exportOptionsPlist "$options" "${provisioning[@]}"
fi
