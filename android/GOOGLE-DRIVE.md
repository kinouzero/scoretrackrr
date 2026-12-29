# Set up optional Google Drive sync

Local play works without a Google account. Sync requires Google Play services and an Android OAuth client for the signing certificate installed on the device. Development and release signatures are different.

## Configure Google Cloud

1. Open the [Google Cloud console](https://console.cloud.google.com/) and select the project for Scoretrackrr. Keep Android clients that should share the same app data in this project. [Enable the Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com).
2. In [Google Auth Platform](https://console.cloud.google.com/auth/overview), configure branding, support contact, privacy policy and audience. While testing, add the Google accounts that will use the beta. Under **Data Access**, add only `https://www.googleapis.com/auth/drive.appdata`.
3. Run `./gradlew :app:signingReport` from this directory. For an existing APK, use the Android SDK command `apksigner verify --print-certs path/to/app.apk`. Find the SHA-1 fingerprint of the installed build. For Google Play distribution, use the **app signing** certificate in Play Console. The upload key may differ.
4. Under [Clients](https://console.cloud.google.com/auth/clients), create an **Android** client for `xyz.scoretrackrr.kinou` and that SHA-1 fingerprint. Register a separate client for each signature you distribute. Keep local debug keys private.

The [Android authorization client](https://developer.android.com/identity/authorization) uses the package and signing certificate. No OAuth secret, service account, server client ID or Google services file belongs in the app or GitHub Actions.

## Check the connection

Use two Android devices with Google Play services, the registered builds and one test account. Use fictional player names.

1. On the first device, add a player, open **Settings → Google Drive**, enable **Use Google Drive** and select **Send to Google Drive**. Allow access in the Google dialog and confirm the direction.
2. On the second device, enable the same option and select **Retrieve from Google Drive**. Confirm and check the player.
3. Edit on one device with no match active. Keep both apps open and check that the other device receives the change. Repeat with a paused match. Confirm that edits on both devices while offline prompt a choice on reconnect.
4. Disable sync. Check that the library still opens offline. To use a different account, turn sync off and set it up again. Confirm the selected account before replacing either copy.

If Google refuses access, verify the package and certificate for the installed APK, API activation, audience and test user. Check that Google Play services is available. The [private app data folder](https://developers.google.com/workspace/drive/api/guides/appdata) is hidden in the Drive interface. Google Drive and iCloud are independent.

## Data handling

The app requests an access token only to sync and does not store it. The device keeps a checkpoint with an account fingerprint, a local content digest and the acknowledged Drive revision. A different account requires a new setup. The first transfer and manual replacements require confirmation. Automatic transfers pause on divergent edits, a missing remote copy or an active match.

Each upload creates a new file in the app folder. The client verifies the new content and the set of preceding revisions before retiring superseded files. An interrupted write may leave an older private revision until a later successful upload. If two devices publish competing copies, keep the desired library on its original device and explicitly send it again. The app never combines their scores.
