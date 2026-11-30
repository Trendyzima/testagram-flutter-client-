# Native store signing and release artifacts

The repository's ordinary Flutter CI intentionally builds **unsigned QA artifacts**. It must never substitute a temporary CI key for the production upload/distribution identities.

The manual workflow `.github/workflows/native-store-release.yml` creates production-signed Android and iOS artifacts only after the caller sets `confirm_signed_store_build=true`. It does not upload to Google Play or App Store Connect. It validates the native signing assets, builds the exact selected version, verifies the resulting signatures and uploads short-lived release artifacts plus obfuscation symbols.

## Required GitHub Actions secrets

Configure these in the repository's protected `production` environment:

| Secret | Purpose |
|---|---|
| `TESTAGRAM_ANDROID_UPLOAD_KEYSTORE_BASE64` | Base64 of the stable Android Play upload keystore (JKS) |
| `TESTAGRAM_ANDROID_UPLOAD_KEYSTORE_PASSWORD` | Keystore password |
| `TESTAGRAM_ANDROID_UPLOAD_KEY_ALIAS` | Upload-key alias |
| `TESTAGRAM_ANDROID_UPLOAD_KEY_PASSWORD` | Upload-key password |
| `TESTAGRAM_IOS_DISTRIBUTION_CERTIFICATE_BASE64` | Base64 of the Apple Distribution .p12 certificate |
| `TESTAGRAM_IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` | .p12 import password |
| `TESTAGRAM_IOS_APP_STORE_PROFILE_BASE64` | Base64 of the App Store provisioning profile for the exact app identifier |

Do not put signing keys, certificates, passwords or provisioning profiles in source control, Flutter `--dart-define` values, artifacts, logs or chat messages.

## Required GitHub Actions variables

Set the following public app configuration variables:

- `TESTAGRAM_IOS_TEAM_ID`
- `TESTAGRAM_IOS_BUNDLE_ID` — currently locked to `com.testagram.app`
- `TESTAGRAM_FIREBASE_PROJECT_ID`
- `TESTAGRAM_FIREBASE_MESSAGING_SENDER_ID`
- `TESTAGRAM_FIREBASE_ANDROID_API_KEY`
- `TESTAGRAM_FIREBASE_ANDROID_APP_ID`
- `TESTAGRAM_FIREBASE_IOS_API_KEY`
- `TESTAGRAM_FIREBASE_IOS_APP_ID`
- `TESTAGRAM_FIREBASE_IOS_BUNDLE_ID` — must equal `com.testagram.app`

The workflow fails closed if any required signing or Firebase configuration is absent. It also checks that the iOS profile is an App Store profile for the exact Team ID and bundle ID, carries the production APNs entitlement, disables `get-task-allow`, and is not a development/ad-hoc profile.

## Build procedure

1. Merge this workflow and its configuration tests after Flutter CI passes.
2. Add the production signing assets and public app variables to the protected GitHub environment.
3. Run **Build signed Testagram native store artifacts** from the Flutter repository's Actions tab.
4. Set `confirm_signed_store_build=true`, choose the version and monotonically increasing build number.
5. Retrieve the Android signed AAB and iOS signed IPA artifacts. Keep the matching Android/iOS obfuscation symbol files with the release record.
6. Upload the signed artifacts to the respective store consoles using the account owner's normal release review and approval process.

The workflow does not publish to either store, change production website routing, or activate backend feature flags. Store listing ownership, privacy declarations, screenshots, age ratings, Apple/Google account agreements and final store submission remain account-owner operations.

## Current status

The signing workflow is source code only until its PR is merged and a run with the real protected signing assets succeeds. A successful unsigned QA build is not a signed release. Never rotate or replace an existing Android upload key casually; if an existing Play listing is already established, retain its registered upload key or follow Google's formal key-reset procedure. Apple distribution certificates and profiles must belong to the organization's own Apple Developer account.
