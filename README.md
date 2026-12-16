# Testagram Flutter — Android client

The Flutter repository owns the Testagram Android application, mobile presentation, device integrations and client-side transport. The production product, identity authority, publishing orchestration, canonical data and release authority remain in the Main Testagram repository.

## Owner-approved four-repository integration

| Repository | Sole responsibility |
|---|---|
| [`Trendyzima/blogger-and-GitHub-`](https://github.com/Trendyzima/blogger-and-GitHub-) | Main production website/API, Cloudflare Worker/D1, Google identity, Blogger publishing, unified feeds, social records and production deployment |
| [`Trendyzima/federation`](https://github.com/Trendyzima/federation) | ActivityPub protocol implementation, invoked by Main |
| [`Trendyzima/actions-rank`](https://github.com/Trendyzima/actions-rank) | Cross-repository CI/contracts and reviewed immutable source pins; no runtime |
| **`Trendyzima/testagram-flutter-client-`** | Android/mobile UX and Main public API client |

These repositories are independently versioned. This is an integration of API contracts, not a monorepo merge.

## Ownership and security boundaries

- Main is the sole authority for `testagram.site`, `www.testagram.site`, the production API, Worker/D1, Google OAuth, user authorization and production deployment.
- Google identity is authenticated by Main. Flutter receives only a Main-issued, short-lived access token and rotating refresh credential; Google provider tokens and secrets never enter the app.
- Each creator publishes to a Blogger blog they own and have connected to their Google identity. Blogger remains canonical for posts and media.
- Main verifies connected-blog ownership, media provenance, post reconciliation and feed visibility.
- Flutter calls Main's public product API only. It never calls D1, Blogger APIs with provider credentials, Federation internals, or private services directly.
- Federation is not a second backend. Actions Rank is not a runtime or product ranking service.
- Do not add a separate identity system, database, object store, media CDN, backend or service architecture. Do not add Supabase or Xclone.
- Preserve the Android application ID `com.testagram.app` and its release signing identity. Do not replace an existing store identity.

## Current mobile integration

The Main mobile OAuth bridge is being added in Main PR [#509](https://github.com/Trendyzima/blogger-and-GitHub-/pull/509). Flutter's implementation is on the integration branch and uses:

- `GET /auth/google/mobile/start` with state and PKCE challenge.
- `testagram://oauth/callback` Android app link.
- `POST /api/mobile/auth/exchange` for one-time authorization-code exchange.
- `POST /api/mobile/auth/refresh` for rotating refresh credentials.
- `POST /api/mobile/auth/logout` for device-session revocation.
- `GET /api/me` for the Main-authoritative identity and connected Blogger blogs.
- `GET /api/public/posts` for the unified public Blogger-first feed.
- `POST /api/posts` for canonical Blogger publishing.
- `POST /api/media/upload-session` and `POST /api/media/draft-sync` for Blogger-native media handoff and reconciliation.

The mobile access token is held in memory; the refresh token and pending OAuth verifier/state use Android secure storage. The Main server hashes tokens at rest and rejects reused refresh tokens by revoking the device session.

The current Main-backed Android shell intentionally exposes the verified core journey (feed, account, text publishing and Blogger media publishing). Legacy messaging, calls, wallet, discovery, federation settings and other native feature modules have not all been migrated to Main's public contract; they are not represented as working production features by this shell. They must be ported organ-by-organ against Main-owned endpoints before being re-enabled.

## Blogger-first publishing

The Android composer uses Main's actual Blogger API contract:

1. The user signs in through Main's Google OAuth and selects a connected, writable Blogger blog owned by that identity.
2. Text-only posts are published through Main's `POST /api/posts`.
3. For photo/video posts, Flutter creates a Blogger upload draft. The user completes the binary upload in Blogger's native editor, where Blogger stores the media bytes.
4. For photos, Flutter sends the selected bytes to Main's Mail2Blogger route; Main uses the creator's authorized Google/Gmail connection to deliver the image to that creator's Blogger blog. For native video, the user completes the upload in Blogger's native editor. Flutter asks Main to synchronize the exact resulting Blogger post. Main verifies the saved Blogger media, records its canonical URL and ownership, and returns registered media references.
5. Flutter sends the caption, media reference and `sourceMediaAssetId` to Main. Main updates the same canonical Blogger draft and confirms publication.
6. The unified feed reads from Main's `/api/public/posts`. Blogger native video embeds are rendered inline in an allowlisted Android WebView.

Photo bytes are sent through Main's Mail2Blogger integration, not to a Testagram object store. Native video bytes are uploaded through Blogger's editor because Blogger's native video player is the canonical playback path. Blogger connection is currently completed on the Testagram website before the connected blog appears in Android; native in-app Blogger connection and multi-photo batching remain follow-on integration work.

## API origin

Main's checked-in Worker configuration declares `https://api.flixnet.testagram.site`. Flutter uses that as its application default. The declaration is not proof of live DNS, TLS, production health or successful API acceptance. Never use the production API for CI or staging tests.

Use an isolated staging origin for local runs:

```sh
flutter pub get
flutter analyze
flutter test --reporter expanded
flutter run --dart-define=TESTAGRAM_API_URL=https://your-isolated-staging-api.example
```

Never put OAuth secrets, Google provider tokens, refresh tokens, signing keys or service credentials in Dart defines, source code or app bundles.

## Build and test

The repository intentionally generates native platform scaffolding in CI:

```sh
flutter create --org com.testagram --project-name app --platforms=android,web .
python3 tool/configure_native_push_platforms.py
flutter pub get
dart run tool/check_dependency_boundary.dart
flutter analyze
flutter test --reporter expanded
flutter build apk --debug
flutter build apk --release
flutter build appbundle --release
```

CI Android release-mode APK/AAB artifacts are QA builds, not production-signed store releases. They are not evidence of real Google OAuth, Blogger publishing or native video acceptance.

## Production release boundary

This repository does not deploy `testagram.site` or `www.testagram.site`. Production web/API/DNS/HTTPS/Worker/D1 deployment and monitoring remain exclusively in [Main](https://github.com/Trendyzima/blogger-and-GitHub-).

The Android release requires:
1. Main PR #509 reviewed and merged.
2. The mobile D1 migration applied before Worker deployment.
3. Main's mobile OAuth and bearer-session routes deployed and health-checked.
4. Flutter CI passing, including analyze, tests, Android APK and AAB builds.
5. Real-device Google OAuth, refresh/revocation, connected-blog ownership and Blogger publishing acceptance.
6. A real Blogger native video test with inline playback, seeking and fullscreen.
7. An approved Android signing workflow and owner-controlled Play release.

Until those steps pass, status is **integration in progress**, not 100% production-ready.
