# Native push notifications

The Flutter client obtains FCM tokens only on Android and iOS, only after the user has an authenticated Testagram Backend session, and only when the matching Firebase app configuration is supplied at build time.

## Client build configuration

Supply the public Firebase app metadata as Flutter build defines:

- `TESTAGRAM_FIREBASE_PROJECT_ID`
- `TESTAGRAM_FIREBASE_MESSAGING_SENDER_ID`
- `TESTAGRAM_FIREBASE_ANDROID_API_KEY`
- `TESTAGRAM_FIREBASE_ANDROID_APP_ID`
- `TESTAGRAM_FIREBASE_IOS_API_KEY`
- `TESTAGRAM_FIREBASE_IOS_APP_ID`
- `TESTAGRAM_FIREBASE_IOS_BUNDLE_ID` (defaults to `com.testagram.app`)

These values identify the Firebase applications; they are not service-account secrets. Never put a service-account JSON document, APNs signing key, or Backend token-encryption key in the Flutter bundle.

If the Firebase values are absent, the app remains usable and push registration is skipped. The CI build intentionally uses no Firebase project credentials.

## Native platform requirements

The CI scaffold step configures Android minSdk 24 for the current Firebase Messaging release and generates iOS APNs entitlements:

- Debug: `aps-environment=development`
- Release: `aps-environment=production`
- Profile: `aps-environment=development`

The iOS app must be signed with a provisioning profile that includes Push Notifications. Configure the Apple APNs authentication key in the Firebase project used by the iOS app. The iOS FCM token is registered with Backend as provider `fcm`; the Backend's direct APNs adapter is a separate provider path.

## Backend configuration and activation

The Backend dispatcher remains disabled until operators have:

1. Applied the additive `notification_push_attempts` migration using the backup-first self-hosted migration script.
2. Set a random 32-byte hexadecimal `TESTAGRAM_PUSH_TOKEN_ENCRYPTION_KEY`.
3. Supplied the FCM service-account JSON to `TESTAGRAM_FCM_SERVICE_ACCOUNT_JSON`.
4. Supplied the Apple Team ID, Key ID, topic/bundle ID and P-256 private key for direct APNs devices.
5. Confirmed the correct production/sandbox APNs host.
6. Set `TESTAGRAM_PUSH_DELIVERY_ENABLED=true` only after those checks.

The FCM service-account JSON and APNs private key belong only in the Backend's protected deployment environment. Do not commit them to GitHub or place them in Flutter build defines.

## Delivery contract

The Backend sends only an opaque event ID, event type and the fixed `/notifications` route in its data payload. The OS-visible notification text is the generic “You have new activity”. Message bodies, wallet amounts, email addresses and event payloads are never sent through the provider payload. The app opens the authenticated notifications inbox, which fetches the actual event from Backend.

The app re-registers on token refresh and revokes the current device registration before account sign-out when the Backend is reachable. Registration failure never blocks sign-in. The provider worker records ambiguous provider outcomes as `uncertain` and does not blindly resend them.

## Live acceptance still required

CI proves the source, builds and migration contract; it does not prove that a real Android or iOS device receives a provider notification. Before enabling the worker in production, verify a signed Android build and a signed iOS build against the actual Firebase/Apple projects, then exercise registration, provider acknowledgement, notification open, token refresh and device revocation on real devices.
