# Contributing to Scoretrackrr

The iPhone and iPad interface uses SwiftUI. Android uses Kotlin and Jetpack Compose. Both run the same TypeScript scoring rules offline. Start with the [architecture](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Architecture) and [scoring guide](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Scoring-Engine).

## Set up the project

Use Node 26.13.0 from `.node-version` and pnpm 12.21.0 from `package.json`. Initialize the wiki submodule in a fresh checkout.

```sh
git submodule update --init --recursive
pnpm install --frozen-lockfile
pnpm build
```

The build produces `dist/native/scoretrackrr.js`. Run it again after changing the shared scoring or translation files. Both native projects need this generated resource. No server is required.

## Mobile builds

### iPhone and iPad

Use macOS and Xcode 27 with the iOS SDK. The iPhone and iPad deployment target is iOS 16 or later. If necessary, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Run `pnpm mobile:ios` to test JavaScriptCore and storage, then verify an unsigned Release archive. For simulator development, open `ios/App/App.xcodeproj`, select the App scheme, choose a simulator and run.

### Android

Use JDK 21, Android SDK platform 37 and build tools 37.0.0. Set `JAVA_HOME` and `ANDROID_HOME` accordingly. Run `pnpm mobile:android` for the JVM tests, lint and the debug APK. Install `android/app/build/outputs/apk/debug/app-debug.apk` on an Android 8.0 or newer test device. Open `android/` in Android Studio for development.

For optional sync on Android, follow the [Google Drive setup guide](android/GOOGLE-DRIVE.md). Google sign-in grants access to the app’s private data in Drive. Local scoring works offline.

### Test a score on a disposable device

After `pnpm build`, run `bash scripts/test-mobile-ui.sh ios` or `bash scripts/test-mobile-ui.sh android` on a development machine. Each command creates its own device, scores a Mölkky throw, undoes it and checks pause and resume. It removes the test device on exit.

- For iOS, install a simulator runtime compatible with iPhone 17e.
- For Android, set `ANDROID_HOME`, install the emulator and the API 36 Google APIs system image for your CPU. Port 5580 must be free. Set `UI_EMULATOR_PORT` to choose another even port.

Manual builds and version tags run both device checks. The Android emulator test must pass before publishing the GitHub release or Android packages. The iPhone simulator test must pass before signing and uploading to TestFlight.

### Upgrade and sync checks

Use the same application ID and signing identity for upgrade tests. The 0.3.0 app uses `xyz.scoretrackrr.kinou` and has no access to the private files of the 0.2.0 beta. Use fixtures to exercise recovery from older files. Use a disposable simulator or emulator with synthetic profiles for failed writes, damaged files and migration tests.

Run the [device sync checks](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Testing#device-checks-before-release) separately for iCloud Drive and Google Drive. Use a test account and synthetic data. Confirm the first transfer on each device, check that automatic sync waits for the match to end or pause, and verify that conflicting edits require a choice.

## Quality checks

```sh
pnpm check
pnpm lint
pnpm coverage
python3 -B -m unittest discover -s tests -p '*_test.py'
pnpm mobile:ios
pnpm mobile:android
```

`check` validates translations, local documentation links, generated validators and TypeScript. `lint` checks ESLint and Prettier. `pnpm test` runs Vitest without coverage. See [testing](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Testing) and [coverage](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Coverage) for scope.

- Change trusted schemas in `src/lib/domain/engine/schemas.ts`, then run `pnpm generate:engine`. Treat stored data as untrusted input.
- Update the shared game forms under `src/native/` and both platform interfaces when an interaction changes. Preserve historical definitions, saved match order and the [storage format](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Storage).
- Keep UI strings in the [translation resources](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Translations). Verify English and French with light and dark appearance, large text and screen readers.
- For launcher artwork only, install Chromium with `pnpm exec playwright install chromium`, edit `static/icons/icon.svg` and run `pnpm generate:icons`.

## Android distribution

Use Python 3.11 or later and the Android tools above. Put `$JAVA_HOME/bin` on `PATH`. Build and verify the APK and app bundle without production credentials.

```sh
export ANDROID_BUILD_NUMBER=1
pnpm mobile:android:release
```

Set `ANDROID_BUILD_NUMBER` to a positive integer higher than your previous release, up to [Google Play’s limit of 2,100,000,000](https://developer.android.com/studio/publish/versioning). The APK and app bundle use this value as their `versionCode`.

This command runs release lint, checks both manifests and APK alignment, verifies the mobile scoring engine and both offline languages, then exercises signing with a temporary key. It discards the test signatures and records the verified package hashes in `dist/android/verified.json`.

### Sign a local release

Back up the approved [Android signing key](https://developer.android.com/studio/publish/app-signing) in a secure location. Keep the keystore outside this checkout. Load credentials from your secret manager only for the signing step.

| Environment variable | Value |
| --- | --- |
| `ANDROID_KEYSTORE_PATH` | Absolute path to the release keystore |
| `ANDROID_STORE_PASSWORD` and `ANDROID_KEY_ALIAS` | Keystore password and signing entry |
| `ANDROID_KEY_PASSWORD` | Entry password if different from the keystore password |
| `ANDROID_SIGNING_CERT_SHA256` | Expected SHA-256 fingerprint of the public certificate, with or without colons |

Keep the same `ANDROID_BUILD_NUMBER` and run `pnpm mobile:android:sign`. It refuses an unexpected certificate or a package that changed after verification. The output directory `dist/android/<version>-<number>/` contains one signed APK, one signed Android App Bundle and `SHA256SUMS`. The command never replaces an existing output directory.

Run `shasum -a 256 -c SHA256SUMS` inside the output directory. Verify the [APK certificate](https://developer.android.com/tools/apksigner) and install the APK on a test phone or tablet. Register the [Google Drive client](android/GOOGLE-DRIVE.md) for each installed certificate, including the Play app signing certificate if it differs from the upload certificate.

### Enable GitHub delivery

1. Restrict the `android-release` environment to protected release tags. Add `ANDROID_KEYSTORE_BASE64` as a single-line Base64 secret in place of `ANDROID_KEYSTORE_PATH`. Store the passwords and alias as environment secrets.
2. Check that the workflow run number is higher than previously distributed build numbers. Set `ANDROID_SIGNING_CERT_SHA256` as a **repository variable** to enable the signing job. Leave it unset for verification only.
3. On an approved version tag, check the APK and `APK-SHA256SUMS` on the release. Additional builds of the same version keep the previous files and include a checksum named `<apk-filename>.sha256`. Download the matching pair and run `sha256sum --check <checksum-file>`. GitHub delivery works with Google Play disabled.

The workflow summary shows each delivery channel separately. The signing job keeps the signed APK and app bundle together for 30 days. If GitHub received only one file, rerun **Publish the signed APK and checksum** in the same workflow run. It verifies the original signed artifact against the signing job’s SHA-256, checks existing release files and uploads only the missing file. A mismatch stops delivery and preserves the published files. Investigate the discrepancy before preparing another build.

### Google Play internal testing

The optional Google Play job updates a private test by invitation. Public Android distribution is a separate decision. Leave `GOOGLE_PLAY_INTERNAL_ENABLED` unset until the first internal release is available.

#### Set up the first test in Play Console

1. Complete [developer registration](https://support.google.com/googleplay/android-developer/answer/6112435?hl=en) and create Scoretrackrr in [Play Console](https://play.google.com/console/). Use the Android package `xyz.scoretrackrr.kinou`.
2. Choose the [Play app signing key](https://developer.android.com/studio/publish/app-signing) before distributing builds. To support updates between the GitHub APK and Play, the installed signatures must match. Google may sign installed apps with a different key from the bundle upload key. Register each installed certificate separately for [Drive sync](android/GOOGLE-DRIVE.md).
3. In **Testing → Internal testing**, create the [first release](https://support.google.com/googleplay/android-developer/answer/9859348?hl=en). Upload the signed `-mobile.aab` from the GitHub Actions artifact or an approved local release. Its version code must be lower than the next CI run number. Complete the rollout and wait for the build to become available.
4. Under **Testers**, add the invited Google accounts and share the [opt-in link](https://support.google.com/googleplay/android-developer/answer/9845334?hl=en) from that tab. Install on a test device before enabling updates.

#### Allow GitHub Actions to send updates

1. Enable the [Google Play Android Developer API](https://developers.google.com/android-publisher/getting_started), IAM Service Account Credentials API and Security Token Service API in Google Cloud. Create a dedicated service account. In Play Console, grant it app-level read access and [Release apps to testing tracks](https://support.google.com/googleplay/android-developer/answer/9844686?hl=en) for Scoretrackrr only. Leave production and tester management permissions disabled.
2. Configure [Workload Identity Federation for GitHub](https://cloud.google.com/iam/docs/workload-identity-federation-with-deployment-pipelines) with issuer `https://token.actions.githubusercontent.com`. Map `google.subject=assertion.sub` and `attribute.repository_id=assertion.repository_id`. Use a dedicated pool and provider. Restrict its attribute condition to this repository, workflow, tag pushes and environment. Replace both numeric ID placeholders with the values from `gh api repos/kinouzero/scoretrackrr --jq '[.id, .owner.id]'`.

   ```text
   assertion.repository_id == 'REPOSITORY_ID' &&
   assertion.repository_owner_id == 'OWNER_ID' &&
   assertion.event_name == 'push' &&
   assertion.ref.startsWith('refs/tags/v') &&
   assertion.workflow_ref == 'kinouzero/scoretrackrr/.github/workflows/ci.yml@' + assertion.ref &&
   assertion.environment == 'google-play-internal'
   ```

3. Grant `roles/iam.workloadIdentityUser` on this service account to the pool's `attribute.repository_id/REPOSITORY_ID` principal set. The [Google auth action](https://github.com/google-github-actions/auth) requests a short-lived access token. Keep service account keys out of GitHub.
4. In GitHub, create or open the `google-play-internal` environment and allow only protected version tags. Set its **environment variables** `GOOGLE_PLAY_WORKLOAD_IDENTITY_PROVIDER` to `projects/PROJECT_NUMBER/locations/global/workloadIdentityPools/POOL_ID/providers/PROVIDER_ID` and `GOOGLE_PLAY_SERVICE_ACCOUNT` to the service account email.
5. Check the active test build and pending changes in Play Console. Set the **repository variable** `GOOGLE_PLAY_INTERNAL_ENABLED` to `true` last. The next eligible release tag triggers delivery. Remove this variable to pause future updates without affecting APK or Apple delivery.

See the [release checklist](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Releases#send-an-update-to-internal-testers) for verification and retries.

## Documentation screenshots

Use synthetic data and native screenshot tools on the simulator and emulator. Update the wiki image inventory and run `pnpm check:docs`. Follow [wiki maintenance](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Wiki-Maintenance) to keep one wiki commit per release.

## CI checks

The CI workflow runs extended CodeQL checks on `master`, pull requests and a weekly schedule. Leave GitHub's default CodeQL setup off when this workflow is active. The Android analysis builds the scoring engine, app, unit tests and instrumentation tests. Only that job uses `-Pcodeql` to select Kotlin and Compose 2.4.20 for [extractor compatibility](https://codeql.github.com/docs/codeql-overview/supported-languages-and-frameworks/). Regular checks and packages use 2.5.0.

Check the shared and Android jobs on `master` before pushing the release tag. Investigate any failed checks. A Mac waiting for capacity does not block Android distribution. On a release tag, one `xcode-27` runner handles Swift tests, the simulator, the release archive, signing and upload. Branches, pull requests and manual runs keep a separate unsigned iOS check.

If GitHub reports that no runner acquired a job and no steps ran, retry only that job with `gh run rerun RUN_ID --job JOB_ID`. Check the step logs before retrying any job that started a delivery. A failed Apple job can coexist with a successful Android release. Check each channel before retrying.

## Releases

A stable version tag on the approved `master` history starts publication after verification. Review the [release procedure](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Releases) and [Apple checklist](ios/AppStore/README.md) before pushing a tag. Use the existing application identifiers, update the version and release notes, and test an in-place upgrade with saved data. Never commit signing material.
