# Scoretrackrr on the App Store

The web and Android builds do not require an Apple account. The App Store version uses the version in the root package manifest and the existing bundle identifier in Capacitor and Xcode.

## Prepare the listing

1. Confirm paid membership and review pending agreements. Keep the explicit identifier `app.scoretrackrr.mobile` and the default Capacitor origin stable for future upgrades.
2. Use the existing [Scoretrackrr app record](https://appstoreconnect.apple.com/apps/6852797924/distribution) for uploads. The first release is free in France for iPhone and iPad. Its primary language is French (France), with English (U.S.) localization. The category is Utilities.
3. Review distribution territories, price, content rights, age rating, copyright, regulatory status and review contact with the account holder. Keep the bundled privacy.html and the [public privacy policy](https://github.com/kinouzero/scoretrackrr/wiki/Privacy) in sync. Verify the [support contact](https://github.com/kinouzero/scoretrackrr/issues).
4. Review the privacy answers and export declaration against the exact release. No advertising or analytics SDK is included. Check the optional Gravatar email digest and network metadata against the provider's retention terms. Do not select a blanket privacy declaration without review.
5. Provide current, localized, opaque screenshots using synthetic data. Check the dimensions requested by App Store Connect. Build 1 uses 1206 × 2622 for iPhone and 2064 × 2752 for iPad. Never include a real backup or private account details.

## Check iCloud and photos

Associate the iCloud Documents container `iCloud.app.scoretrackrr.mobile` with the explicit app ID. Use automatic provisioning and verify the signed entitlements. Test with synthetic profiles on an iPhone and iPad using the same iCloud account. Push data from the iPhone, then pull it on the iPad. Check that opening the app or editing a score offline never merges data. Cancel each replacement once and verify that the destination stays unchanged. Check the camera and library choices in the native image picker.

## Configure GitHub Actions

Use **Settings → Environments → testflight** in the [Scoretrackrr repository](https://github.com/kinouzero/scoretrackrr/settings/environments). Restrict deployments to selected tags matching `v*.*.*`. Limit who can create and move release tags. The workflow also verifies the tag, source commit, version and remote `master` history before each Apple job.

Create a dedicated [App Store Connect team API key](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/) under **Users and Access → Integrations → App Store Connect API → Team Keys**. Use an account with App Manager access for submission and the permissions required for automatic provisioning and [cloud signing](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/). Team keys can affect other apps on the same team. Keep the downloaded file in secure storage. Apple only allows one download.

| Environment setting | Name | Value |
| --- | --- | --- |
| Secret | `ASC_PRIVATE_KEY` | Full contents of the downloaded `.p8`, including both PEM delimiters and line breaks |
| Variable | `ASC_KEY_ID` | Key ID in Team Keys |
| Variable | `ASC_ISSUER_ID` | Issuer ID in Team Keys |
| Variable | `APPLE_TEAM_ID` | Ten-character team ID from the Apple Developer membership |

Upload the file to the environment secret directly from a trusted Mac if you prefer the GitHub CLI. Replace the example path with the private file's location.

```sh
gh secret set ASC_PRIVATE_KEY --repo kinouzero/scoretrackrr --env testflight < /path/to/AuthKey_KEYID.p8
```

## Publish from a release tag

1. Prepare the listing and review information above. Update the version and the French and English release notes in [whats-new.json](whats-new.json) alongside `package.json`. Check the text before tagging.
2. Follow the [release procedure](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Releases). After the GitHub release and images succeed, the macOS job checks Apple's iOS builds and uploads for that version. It starts at 1 or adds one to the highest used number, including uploads that are still processing. Version 0.2.0 build 3 is followed by 0.2.0 build 4. Version 0.3.0 starts at 1. Avoid simultaneous uploads from Organizer.
3. The macOS runner stages a Release archive without Apple credentials. Xcode then exports an App Store IPA with automatic cloud signing. Before [uploading with altool](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/), CI rechecks the tag and available build number, unpacks the IPA and verifies its signature, team, bundle, version, iCloud entitlements and export declaration. The key files are temporary. TestFlight group membership stays unchanged.
4. The iOS app includes the owner's [export compliance declaration](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption) in `ios/App/App/Info.plist`. The Boolean `ITSAppUsesNonExemptEncryption` is set to `false` for the current app and its libraries. If Apple returns `null` after processing, CI [applies the verified declaration](https://developer.apple.com/documentation/appstoreconnectapi/buildupdaterequest/data-data.dictionary/attributes-data.dictionary) once to that exact build. It polls every 30 seconds for up to about 40 minutes and stops if Apple reports a conflicting answer. Reassess this declaration whenever encryption use changes, including in dependencies. Update the plist, IPA verification and review automation together.
5. The job creates the iOS version if necessary and fills missing **What's New** fields for updates. It enables [automatic release after approval](https://developer.apple.com/documentation/appstoreconnectapi/appstoreversionupdaterequest/data-data.dictionary/attributes-data.dictionary) for new versions and editable drafts. It preserves any scheduled release or earliest release date. Before submitting, CI checks that only this version and build are selected. Check the [review status](https://appstoreconnect.apple.com/apps/6852797924/distribution) after the job finishes.

### Recover a failed run

- The archive, cloud signing and upload steps have separate time limits of 20, 10 and 15 minutes. If signing fails, check the team, key permissions, iCloud container and Apple agreements. If upload times out, check App Store Connect for the build number in the log before retrying.
- If upload succeeded, fix missing metadata, compliance answers or review issues in App Store Connect. In GitHub Actions, rerun only the **Submit the processed build to App Review** job to reuse that exact build. After a delivery attempt, the same workflow run refuses to allocate a different build number. A new tag push starts a new workflow run.
- CI leaves an in-progress review, a draft with other items and a different build already prepared for review untouched. Resolve any conflict in App Store Connect and rerun the review job. If the owner [withdraws the old submission](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/remove-a-submission-from-review/), wait for **Developer Rejected** before retrying. Use a new version for an app that has already shipped.

## Sign and upload locally

Use a Mac with full Xcode, the paid team in Xcode's Apple Accounts and permission to manage signing. Export `APPLE_TEAM_ID` in the shell. Set `MOBILE_BUILD_NUMBER` to a new positive integer for every upload of the same version. The first local build defaults to 1. Optional App Store Connect API authentication uses `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. Keep the private key outside this repository.

- `pnpm mobile:ios` verifies a local Release archive without signing or sending it.
- `pnpm mobile:archive` creates a signed archive with automatic provisioning in `build-ios/archive/Scoretrackrr.xcarchive`. Inspect the result in Xcode Organizer.
- `pnpm mobile:upload` builds and sends the selected version to App Store Connect with automatic signing. Alternatively, distribute the reviewed archive through Organizer. Use only one upload method per build number.

After processing, test the uploaded build on an iPhone and iPad through TestFlight. Verify data retention on upgrade, the optional dartboard, and the privacy link. Select the processed build, complete the listing, choose release timing, and submit for review. Upload alone does not publish an app.

## Review notes

No login, subscription, server, or external accessory is required to score a game. Select Games, choose a game, add two players and start scoring. For darts, choose X01 or Cricket and enter scores manually. The optional Bluetooth control pairs with a GranBoard 3s for automatic input. Settings contains JSON backup, restore, appearance, language and privacy information. On iOS you can also explicitly send or retrieve your data using your own iCloud account.
