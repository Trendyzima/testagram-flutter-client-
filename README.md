# Testagram Flutter client

The native Android application and Flutter presentation client for Testagram.

This repository owns mobile UI, navigation, device integrations, local presentation state and the public-API transport. It does **not** own canonical accounts, posts, media, social graph, federation delivery, production hosting or backend infrastructure.

## The four-repository Testagram integration

| Repository | Responsibility |
|---|---|
| [`blogger-and-GitHub-`](https://github.com/Trendyzima/blogger-and-GitHub-) | Main production website, Cloudflare Worker/D1, Google OAuth, Blogger publishing, canonical feeds and production release authority |
| [`federation`](https://github.com/Trendyzima/federation) | Reusable ActivityPub protocol implementation; no direct Flutter calls |
| [`actions-rank`](https://github.com/Trendyzima/actions-rank) | Cross-repository CI, compatibility checks and reviewed immutable source pins; no runtime |
| **`testagram-flutter-client-` (this repository)** | Android/mobile application and public API client |

The four repositories remain independently versioned. This is an integration of contracts and runtime responsibilities, not a monorepo merge.

## Non-negotiable ownership boundaries

- Main is the sole production authority for `testagram.site`, `www.testagram.site`, API routing, Worker/D1, user authorization and release.
- Google identity and Main's verified account ownership are authoritative. Flutter must never link accounts merely because email strings match.
- Each creator publishes through their own authorized Blogger blog. Blogger remains canonical for posts and media; do not introduce a shared Testagram media bucket or a second publishing database.
- Federation protocol code is called by Main's server-side integration. Flutter uses Main's public product API only.
- Actions Rank validates contracts and revisions. It is not a product-ranking service or request-path gateway.
- No direct Flutter connections to D1, databases, object storage, Blogger provider credentials, Federation internals or private services.
- Do not introduce Supabase, Xclone, a separate backend, a second identity provider, or a replacement media system.
- Preserve the Android application ID and release signing identity until a separately approved migration plan exists; changing either can prevent in-place updates.

## Important integration status

The Flutter client currently contains a substantial native application and a Testagram-owned bearer-token/password authentication stack. That stack is **not yet compatible with the Main production Worker**.

The inspected Main Worker currently uses its signed `flixnet_session` cookie for application authorization and Google OAuth routes (`/auth/google/start`, `/auth/google/callback`). It exposes Blogger-first publishing routes including `GET /api/public/feed`, `POST /api/posts`, and `GET /api/capabilities`. The inspected Worker does not expose the Flutter client's expected `/api/auth/signup`, `/api/auth/login`, or `/api/auth/refresh` endpoints. Nor does the Main Worker currently expose the Flutter client's assumed `/api/feed/home` contract.

Therefore:
- A configured API hostname is not proof of client compatibility.
- Flutter's current native-password sign-in and bearer-token flows must not be represented as production-integrated.
- Do not deploy this client as a production replacement or enable publishing until Main provides a reviewed mobile OAuth/session bridge and versioned mobile API contract.
- Do not fake endpoints, silently create parallel accounts, return mock feed data, or report a media publish as successful before Blogger reconciliation.

The authoritative current gap register and implementation sequence is [`docs/four-repository-integration.md`](docs/four-repository-integration.md). App startup is deliberately fail-closed in source (`mainApiIntegrationReady = false`); a Dart define cannot override this gate. The existing native feature code is retained for migration; its feature presence is not evidence that each feature is supported by Main.

## API origin

The current Main Worker configuration declares the custom API domain `api.flixnet.testagram.site`. This repository-derived origin is used as the default for development configuration. It does **not** make Flutter authentication or product routes compatible. Confirm Main's deployment configuration again before any release or DNS change.

Override the origin only for an isolated development/staging environment:

```sh
flutter run --dart-define=TESTAGRAM_API_URL=https://your-staging-api.example
```

Never put secrets, provider credentials, signing keys, refresh tokens or service tokens in Dart defines, `.env` files, source code or app bundles.

## Build and test

```sh
flutter pub get
dart run tool/check_dependency_boundary.dart
flutter analyze
flutter test --reporter expanded
flutter build apk --debug
```

A green local test suite validates Flutter code and mocked contracts only. It does not prove Main API compatibility, Blogger publishing, media playback, federation or production readiness.

## Release policy

This repository may build preview artifacts for review. Production domain configuration, DNS, Worker/D1 migrations, OAuth secrets and production deployment remain exclusively controlled by the Main repository's reviewed release workflow. A Flutter PR merge or build is never permission to deploy.

Production acceptance requires:
1. A Main-owned mobile OAuth flow with PKCE, one-time authorization code exchange, revocation and account/session validation.
2. A versioned Main public API contract implemented by the Flutter client.
3. Connected-blog discovery constrained to the authenticated Google account's owned blogs.
4. A real Blogger-backed text + photo + native-video post reconciled to one creator-owned canonical post.
5. Feed parity and correct creator ownership between web and Flutter.
6. Main-mediated federation and cross-repository CI against immutable revisions.
7. Flutter analyze/tests/Android build and real-device staging acceptance.
8. Main-owned production release and post-deploy monitoring.

Until these gates pass, status is **integration in progress**, not production-ready.
