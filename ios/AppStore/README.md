# Scoretrackrr on the App Store

The iPhone and iPad app uses the version in the root package manifest and the existing bundle identifier in the SwiftUI project. Android builds run independently of the Apple account.

## Prepare the listing

1. Confirm paid membership and review pending agreements. Keep the explicit identifier `xyz.scoretrackrr.kinou` and the iCloud container stable for future upgrades.
2. Use the [Scoretrackrr app record](https://appstoreconnect.apple.com/apps/6853679433/distribution) for uploads. Version 0.3.0 starts at build 1 as a new installation with separate local and iCloud storage. The first release is free in France for iPhone and iPad. Its primary language is French (France), with English (U.S.) localization. The category is Utilities.
3. Review distribution territories, price, content rights, age rating, copyright, regulatory status and review contact with the account holder. Keep `static/privacy.html` and the [public privacy policy](https://github.com/kinouzero/scoretrackrr/wiki/Privacy) in sync. Verify the [support contact](https://github.com/kinouzero/scoretrackrr/issues).
4. Review the privacy answers and export declaration against the exact release. No advertising or analytics SDK is included. Check the optional Gravatar email digest and network metadata against the provider's retention terms. Do not select a blanket privacy declaration without review.
5. Provide current, localized, opaque screenshots using synthetic data. Check the dimensions requested by App Store Connect. Build 1 uses 1206 × 2622 for iPhone and 2064 × 2752 for iPad. Never include a real backup or private account details.

## Check iCloud and photos

Associate the iCloud Documents container `iCloud.xyz.scoretrackrr.kinou` with the explicit app ID before creating the distribution profile. Verify the signed entitlements. Test with synthetic profiles on an iPhone and iPad using the same Apple Account.

1. Enable iCloud Drive on both devices. Cancel the first send and retrieval once each. Verify that neither enabling sync nor canceling a transfer changes the destination.
2. Send the iPhone library to iCloud, then retrieve it on the iPad. Make a change on each device in turn. Verify that the other device picks it up automatically while open and after returning to the foreground. Check that local preferences stay unchanged.
3. Check that sync waits for an active match to pause or finish and protects unsaved scores. Edit both libraries offline, reconnect and verify that sync pauses until you choose a copy. Check both choices with separate test data.
4. Disable sync, make another change and reenable it. Verify that sync waits for a new confirmed transfer. Check the camera and library choices in the native image picker.

## Check the live score features

1. On a supported iPhone, enable **Live Activities**. Start a game and check the anonymous scores on the Lock Screen and in the Dynamic Island. Tap the activity to return to the game. Check the countdown in Time’s Up! and verify that pausing the match ends the activity.
2. Connect an external display and enable it in Settings. Verify that only the game and scores appear and that backgrounding the app hides them.
3. Test on-device voice commands in both languages. Confirm a score and check that only the selected sound effect plays. Deny microphone access and verify that manual scoring still works. Review microphone purpose strings before submission.

## Configure GitHub Actions

On release tags, Swift tests, simulator checks, archiving, signing and TestFlight upload share one GitHub-hosted [`xcode-27` runner](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md). The archive script checks the SDK, version and build number of the app and its Live Activities extension in the archive and again in the signed IPA before upload. Use Xcode 27 or later with the iOS SDK. The app supports iOS and iPadOS 16 or later.

Only `kinouzero/scoretrackrr` can publish a tag. Before signing, upload and review, CI checks the numeric Apple ID against the release script and verifies the bundle ID returned by Apple against `package.json`.

Use **Settings → Environments → testflight** in the [Scoretrackrr repository](https://github.com/kinouzero/scoretrackrr/settings/environments). Restrict deployments to selected tags matching `v*.*.*`. Limit who can create and move release tags. The workflow also verifies the tag, source commit, version and remote `master` history before each Apple job.

### Prepare the signing identity and API key

1. On a trusted Mac, create a dedicated **Apple Distribution** certificate for the paid team. In Keychain Access, export the certificate and its private key together as a password-protected PKCS#12 (`.p12`) file.
2. In Apple Developer, enable iCloud Documents for `xyz.scoretrackrr.kinou` and select `iCloud.xyz.scoretrackrr.kinou`. [Create an App Store Connect distribution profile](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/) with the certificate from step 1. Download the `.mobileprovision` file.
3. Register `xyz.scoretrackrr.kinou.widget` for the Live Activities extension. Create a separate App Store Connect profile using the same team and certificate. Only the main app uses iCloud Documents.
4. Under **Users and Access → Integrations → App Store Connect API → Team Keys**, create a dedicated [team API key](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/) with the App Manager role. CI uses this key only to check build numbers, upload the signed IPA and submit it for review. Team keys can affect other apps on the same team. Apple allows one download of the `.p8` file.

Store these files and the export password securely outside the repository. Set the following values in the `testflight` environment.

| Environment setting | Name | Value |
| --- | --- | --- |
| Secret | `APPLE_DISTRIBUTION_P12_BASE64` | Base64-encoded `.p12` containing the distribution certificate and private key |
| Secret | `APPLE_DISTRIBUTION_P12_PASSWORD` | Password used to export the `.p12` |
| Secret | `APPLE_APP_STORE_PROFILE_BASE64` | Base64-encoded app profile with iCloud Documents |
| Secret | `APPLE_WIDGET_APP_STORE_PROFILE_BASE64` | Base64-encoded profile for the Live Activities extension |
| Secret | `ASC_PRIVATE_KEY` | Full contents of the downloaded `.p8`, including both PEM delimiters and line breaks |
| Variable | `IOS_APP_ID` | Numeric Apple ID `6853679433` for the Scoretrackrr record |
| Variable | `ASC_KEY_ID` | Key ID in Team Keys |
| Variable | `ASC_ISSUER_ID` | Issuer ID in Team Keys |
| Variable | `APPLE_TEAM_ID` | Ten-character team ID from the Apple Developer membership |

With the GitHub CLI on macOS, replace the example paths and enter the export password at the hidden prompt. Keep the encoded values out of logs and shell history.

```sh
base64 -i /path/to/Distribution.p12 | gh secret set APPLE_DISTRIBUTION_P12_BASE64 --repo kinouzero/scoretrackrr --env testflight
gh secret set APPLE_DISTRIBUTION_P12_PASSWORD --repo kinouzero/scoretrackrr --env testflight
base64 -i /path/to/Scoretrackrr.mobileprovision | gh secret set APPLE_APP_STORE_PROFILE_BASE64 --repo kinouzero/scoretrackrr --env testflight
base64 -i /path/to/ResumeWidget.mobileprovision | gh secret set APPLE_WIDGET_APP_STORE_PROFILE_BASE64 --repo kinouzero/scoretrackrr --env testflight
gh secret set ASC_PRIVATE_KEY --repo kinouzero/scoretrackrr --env testflight < /path/to/AuthKey_KEYID.p8
```

Renew the certificate and both profiles before they expire. When replacing the certificate, regenerate both profiles and update the signing secrets. If a target’s capabilities change, regenerate its profile.

## Publish from a release tag

1. Prepare the listing and review information above. Update the version and the French and English release notes in [whats-new.json](whats-new.json) alongside `package.json` and the Xcode marketing version. Check the text before tagging.
2. Follow the [release procedure](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Releases). After the shared checks, Android build and GitHub release succeed, the Mac runs the Swift tests and an iPhone simulator test before accessing Apple credentials. Android delivery can continue while the Mac is queued. The Mac then checks Apple's iOS builds and uploads for that version. It starts at 1 or adds one to the highest used number, including uploads that are still processing. For example, the first build of 0.3.0 starts at 1 even if the previous version reached build 6. Avoid simultaneous uploads from Organizer.
3. The macOS runner stages a Release archive without Apple credentials. It imports the signing identity into a temporary, isolated keychain and checks each profile’s team, certificate and capabilities. Xcode signs the extension and the app during offline export.
4. Before [uploading with altool](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/), CI rechecks the remote tag, `master` history and available build number. It verifies both signatures, teams, bundle IDs, versions and build numbers in the IPA, along with the app’s iCloud entitlements and export declaration. TestFlight group membership stays unchanged.
5. The iOS app includes the owner's [export compliance declaration](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption) in `ios/App/App/Info.plist`. The Boolean `ITSAppUsesNonExemptEncryption` is set to `false` for the current app and its libraries. If Apple returns `null` after processing, CI [applies the verified declaration](https://developer.apple.com/documentation/appstoreconnectapi/buildupdaterequest/data-data.dictionary/attributes-data.dictionary) once to that exact build. It polls every 30 seconds for up to about 40 minutes and stops if Apple reports a conflicting answer. Reassess this declaration whenever encryption use changes, including in dependencies. Update the plist, IPA verification and review automation together.
6. The job creates the iOS version if necessary and fills missing **What's New** fields for updates. It enables [automatic release after approval](https://developer.apple.com/documentation/appstoreconnectapi/appstoreversionupdaterequest/data-data.dictionary/attributes-data.dictionary) for new versions and editable drafts. It preserves any scheduled release or earliest release date. Before submitting, CI checks that only this version and build are selected. Check the [review status](https://appstoreconnect.apple.com/apps/6853679433/distribution) after the job finishes.

To upload a beta without changing the App Store submission, add the Git trailer `TestFlight-Only: true` to the release commit before tagging it. CI still checks processing and encryption for the uploaded build. It leaves the store version, selected build and review queue untouched. Android internal delivery is unchanged.

If another build of this version or a previous version is already waiting for review or in review, the job reports a warning and leaves that submission intact. The new build stays in TestFlight. To submit it later, resolve the earlier review in App Store Connect and rerun only the review job.

### Recover a failed run

- If signing fails, check the `.p12` password, private key and expiration dates. Check the certificate and bundle ID on each profile and the iCloud container on the app profile. Replace any outdated environment secret before retrying.
- If an API request fails, check the team key, issuer ID, App Manager role and pending Apple agreements. If upload times out, check App Store Connect for the build number in the log before retrying.
- If upload succeeded, fix missing metadata, compliance answers or review issues in App Store Connect. In GitHub Actions, rerun only the **Submit the processed build to App Review** job to reuse that exact build. After a delivery attempt, the same workflow run refuses to allocate a different build number. A new tag push starts a new workflow run.
- CI leaves an in-progress review, a draft with other items and a different build already prepared for review untouched. Resolve any conflict in App Store Connect and rerun the review job. If the owner [withdraws the old submission](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/remove-a-submission-from-review/), wait for **Developer Rejected** before retrying. Use a new version for an app that has already shipped.

## Sign and upload locally

Use a Mac with full Xcode, the paid team in Xcode's Apple Accounts and permission to manage signing. Export `APPLE_TEAM_ID` in the shell. Set `MOBILE_BUILD_NUMBER` to a new positive integer for every upload of the same version. The first local build defaults to 1. Optional App Store Connect API authentication uses `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. Keep the private key outside this repository.

- `pnpm mobile:ios` verifies a local Release archive without signing or sending it.
- `pnpm mobile:archive` creates a signed archive with automatic provisioning in `build-ios/archive/Scoretrackrr.xcarchive`. Inspect the result in Xcode Organizer.
- `pnpm mobile:upload` builds and sends the selected version to App Store Connect with automatic signing. Alternatively, distribute the reviewed archive through Organizer. Use only one upload method per build number.

After processing, test the uploaded build on an iPhone and iPad through TestFlight. Verify data retention on upgrade, the optional dartboard, and the privacy link. Select the processed build, complete the listing, choose release timing, and submit for review. Upload alone does not publish an app.

## Review notes

No login, subscription, server, or external accessory is required to score a game. Select Games, choose a game, add two players and start scoring. For darts, choose X01 or Cricket and enter scores manually. The optional Bluetooth control pairs with a GranBoard 3s for automatic input. Settings includes iCloud Drive sync, appearance, language and privacy information. Optional iCloud sync starts on each iPhone or iPad after you enable it and confirm the first send or retrieval. If both copies change independently, you choose which library to keep.
