# Scoretrackrr on the App Store

The web and Android builds do not require an Apple account. The App Store version uses the version in the root package manifest and the existing bundle identifier in Capacitor and Xcode.

## Prepare the listing

1. Confirm paid membership and review pending agreements. Keep the explicit identifier `app.scoretrackrr.mobile` and the default Capacitor origin stable for future upgrades.
2. Use the existing [Scoretrackrr app record](https://appstoreconnect.apple.com/apps/6852797924/distribution) for uploads. The first release is free in France for iPhone and iPad. Its primary language is French (France), with English (U.S.) localization. The category is Utilities.
3. Review distribution territories, price, content rights, age rating, copyright, regulatory status and review contact with the account holder. Keep the bundled privacy.html and the [public privacy policy](https://github.com/kinouzero/scoretrackrr/wiki/Privacy) in sync. Verify the [support contact](https://github.com/kinouzero/scoretrackrr/issues).
4. Review the privacy answers against the exact release. No advertising or analytics SDK is included. Check the optional Gravatar email digest and network metadata against the provider's retention terms. Do not select a blanket privacy declaration without review. Resolve export compliance in App Store Connect.
5. Provide current, localized, opaque screenshots using synthetic data. Check the dimensions requested by App Store Connect. Build 1 uses 1206 × 2622 for iPhone and 2064 × 2752 for iPad. Never include a real backup or private account details.

## Check iCloud and photos

Associate the iCloud Documents container `iCloud.app.scoretrackrr.mobile` with the explicit app ID. Use automatic provisioning and verify the signed entitlements. Test opt-in, offline changes, a device handoff and a conflicting score on an iPhone and iPad using the same account. Verify the camera and library choices in the native image picker. Use synthetic profiles and keep existing App Store submissions separate from TestFlight testing.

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
3. The job signs with Xcode, verifies the bundle, team and iCloud entitlements and uploads to App Store Connect. The key file is temporary. TestFlight group membership stays unchanged.
4. The review job waits up to about 40 minutes for the exact build. If the workflow reports missing [export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/), enter the answers for this build in App Store Connect. CI checks again every 30 seconds. It never declares encryption use on your behalf.
5. The job creates the iOS version if necessary and fills missing **What's New** fields for updates. Existing text and release timing are preserved. New versions use automatic release after approval. Before submitting, CI checks that only this version and build are selected. Check the [review status](https://appstoreconnect.apple.com/apps/6852797924/distribution) after the job finishes.

### Recover a failed run

- If signing or upload failed, check the team, key permissions, iCloud container and Apple agreements. A new upload recalculates the number from Apple.
- If the build is already uploaded, fix missing metadata, compliance answers or review issues in App Store Connect. In GitHub Actions, choose **Re-run failed jobs** to reuse the uploaded build. Rerunning the entire workflow can upload another build.
- CI leaves an in-progress review, a draft with other items and a different build already prepared for review untouched. Resolve any conflict in App Store Connect and rerun the review job. If the owner [withdraws the old submission](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/remove-a-submission-from-review/), wait for **Developer Rejected** before retrying. Use a new version for an app that has already shipped.

## Sign and upload locally

Use a Mac with full Xcode, the paid team in Xcode's Apple Accounts and permission to manage signing. Export `APPLE_TEAM_ID` in the shell. Set `MOBILE_BUILD_NUMBER` to a new positive integer for every upload of the same version. The first local build defaults to 1. Optional App Store Connect API authentication uses `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. Keep the private key outside this repository.

- `pnpm mobile:ios` verifies a local Release archive without signing or sending it.
- `pnpm mobile:archive` creates a signed archive with automatic provisioning in `build-ios/archive/Scoretrackrr.xcarchive`. Inspect the result in Xcode Organizer.
- `pnpm mobile:upload` builds and sends the selected version to App Store Connect with automatic signing. Alternatively, distribute the reviewed archive through Organizer. Use only one upload method per build number.

After processing, test the uploaded build on an iPhone and iPad through TestFlight. Verify data retention on upgrade, the optional dartboard, and the privacy link. Select the processed build, complete the listing, choose release timing, and submit for review. Upload alone does not publish an app.

## Review notes

No login, subscription, server, or external accessory is required. Select Games, choose a game, add two players and start scoring. For darts, choose X01 or Cricket and enter scores manually. The optional Bluetooth control pairs with a GranBoard 3s for automatic input. Settings contains JSON backup, restore, appearance, language and privacy information.
