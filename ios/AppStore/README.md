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

## Sign and upload

Use a Mac with full Xcode, the paid team in Xcode's Apple Accounts and permission to manage signing. Export `APPLE_TEAM_ID` in the shell. Set `MOBILE_BUILD_NUMBER` to a new positive integer for every upload of the same version. The first local build defaults to 1. Optional App Store Connect API authentication uses `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. Keep the private key outside this repository.

- `pnpm mobile:ios` verifies a local Release archive without signing or sending it.
- `pnpm mobile:archive` creates a signed archive with automatic provisioning in `build-ios/archive/Scoretrackrr.xcarchive`. Inspect the result in Xcode Organizer.
- `pnpm mobile:upload` builds and sends the selected version to App Store Connect with automatic signing. Alternatively, distribute the reviewed archive through Organizer. Use only one upload method per build number.

After processing, test the uploaded build on an iPhone and iPad through TestFlight. Verify data retention on upgrade, the optional dartboard, and the privacy link. Select the processed build, complete the listing, choose release timing, and submit for review. Upload alone does not publish an app.

## Review notes

No login, subscription, server, or external accessory is required. Select Games, choose a game, add two players and start scoring. For darts, choose X01 or Cricket and enter scores manually. The optional Bluetooth control pairs with a GranBoard 3s for automatic input. Settings contains JSON backup, restore, appearance, language and privacy information.
