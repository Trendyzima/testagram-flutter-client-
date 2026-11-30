# Native push setup

Testagram's Backend owns FCM HTTP v1 delivery and encrypted device-token storage. Flutter registers the signed-in device token only after notification permission is granted. Firebase client configuration is public app metadata; never put Firebase service-account JSON, APNs private signing keys, Backend token-encryption keys, or provider secrets in Flutter, a `--dart-define`, or a client build artifact.

## Flutter repository variables

Configure these repository-level Actions variables for `Trendyzima/testagram-flutter-client-`:

- `TESTAGRAM_FIREBASE_PROJECT_ID`
- `TESTAGRAM_FIREBASE_MESSAGING_SENDER_ID`
- `TESTAGRAM_FIREBASE_ANDROID_API_KEY`
- `TESTAGRAM_FIREBASE_ANDROID_APP_ID`
- `TESTAGRAM_FIREBASE_IOS_API_KEY`
- `TESTAGRAM_FIREBASE_IOS_APP_ID`
- `TESTAGRAM_FIREBASE_IOS_BUNDLE_ID` (defaults to `com.testagram.app`)

The Flutter CI passes these variables to Android debug and QA release builds. Empty variables intentionally leave registration inactive; they do not block sign-in or make a build fail. The web client does not register native push devices.

## Backend deployment variables

Keep the following only in the Backend deployment's protected environment/secrets:

- `TESTAGRAM_PUSH_DELIVERY_ENABLED=false` until provider and real-device acceptance is complete.
- `TESTAGRAM_PUSH_TOKEN_ENCRYPTION_KEY` for AES-GCM token encryption.
- `TESTAGRAM_FCM_SERVICE_ACCOUNT_JSON` for FCM HTTP v1.
- Optional direct APNs credentials: `TESTAGRAM_APNS_TEAM_ID`, `TESTAGRAM_APNS_KEY_ID`, `TESTAGRAM_APNS_TOPIC`, and `TESTAGRAM_APNS_PRIVATE_KEY`. These are not needed when iOS uses FCM and Firebase has its APNs key configured.

Never reuse Firebase service-account credentials as client configuration. Do not copy the Backend token-encryption key or APNs signing key to Flutter.

## Acceptance sequence

1. Apply the approved Backend push-attempt migration using the backup-first migration procedure.
2. Configure the Backend secrets and validate FCM OAuth/service-account scope.
3. Configure the Firebase Android and iOS app metadata as repository variables.
4. Build and install Android and iOS apps; grant notification permission and verify each device registers under the authenticated account.
5. Send a test event and verify foreground, background, and terminated-app presentation. Confirm tapping opens the authenticated inbox and fetches the event from Backend.
6. Revoke a device, sign out, rotate the FCM token, and verify old tokens stop receiving events.
7. Only then enable `TESTAGRAM_PUSH_DELIVERY_ENABLED=true` through the controlled deployment process.

A green CI build proves compilation and automated tests only. It does not prove provider acceptance or a real device notification.
