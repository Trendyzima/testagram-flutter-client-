# Testagram Flutter Client

The canonical native Flutter application for Testagram. This repository is intended to replace the Flutter/mobile client currently nested under the legacy legacy client frontend. It is not a second backend and it does not own account, post, social-graph, ranking, federation, or media-storage records.

## Six runtime repositories + API contract control plane

- **This repository — Flutter client:** native presentation, navigation, local UX state, device permissions and API transport.
- **Testagram Backend:** canonical Testagram identity, native authentication, account linking, authorization, profiles, posts, social graph, feed orchestration and public API.
- **Testagram CDN:** media delivery, edge caching and range/HLS transport. Private-media access remains origin-authoritative; the CDN must not turn private storage objects into public URLs.
- **The Algorithm:** private ranking and recommendations. The client never calls it directly.
- **Testagram Data Centre:** deployment, object-storage durability, infrastructure, backups and restore. Storage objects remain private and are not exposed directly by the client.
- **Federated Content:** ActivityPub protocol state and remote delivery. The client never calls it directly.
- **Testagram API:** OpenAPI contracts, private service schemas, event definitions, Dart/TypeScript SDKs, immutable source pins and cross-repository compatibility CI. It is not a runtime service or request-path gateway.

## Hard security boundaries

- Flutter authentication is Testagram-owned. The client uses the Backend's native login, refresh, logout and password-recovery endpoints; it does not use a third-party identity SDK or provider JWTs.
- All authenticated product data operations go through the public Testagram Backend API using short-lived Testagram access tokens. The rotating refresh token is stored in platform secure storage; access tokens remain in memory.
- Media delivery must use the Testagram CDN and the Backend/CDN authorization contract; do not return direct object-storage URLs to clients. Private assets must be authorized at the origin and excluded from shared caching unless the origin explicitly marks them public.
- Never connect from Flutter directly to PostgreSQL/Neon, private service APIs, queues, object-store credentials, or federation/ranking services.
- Never add Supabase SDKs, Supabase URLs/keys, Edge Function calls, or direct database access.
- Never add Upstash or hosted Redis dependencies.
- The Backend must reject unknown or unapproved identities. Do not silently create a canonical account or link accounts by matching email alone.
- Unsupported API operations must show an explicit unavailable/error state; never fabricate success or substitute empty data for a failed request.

## Configure and run

Install the stable Flutter SDK, then provide environment-specific public endpoints at build/run time:

```sh
flutter create --org com.testagram --project-name app --platforms=android,ios,web .
python3 tool/configure_native_push_platforms.py
flutter pub get
flutter analyze
flutter test
flutter run \
  --dart-define=TESTAGRAM_API_URL=https://api.testagram.site
```

The Flutter client needs only the public Testagram Backend URL. For local development, use an HTTPS development endpoint or localhost HTTP. Do not commit credentials, signing keys, tokens, or environment-specific production configuration.

## Current implementation status

The Android application ID is currently `com.xclone.app`. It is retained solely as an installation-compatibility identifier for previously distributed builds, not as Testagram branding, a runtime service, or a dependency. Changing it would prevent in-place Android upgrades and requires a separately approved migration/reinstall plan. Keep the release signing key stable; do not ship a production update signed with a temporary CI key.

The native foundation includes Testagram-owned email/password login, rotating native sessions, Backend access-token transport, authenticated home-feed retrieval, post creation, loading/error/empty states, and a dark-green Testagram visual foundation. Native Polls list, create, vote and results are now available through the Backend polls API.

This is an expanding migration slice, **not full legacy client feature parity or a production release**. The source legacy client Flutter app contains 121 Dart files and 214 GoRouter route patterns; the route-by-route parity ledger is in `docs/legacy client-route-migration-matrix.md`. The destination intentionally does not copy the legacy monorepo or its dependencies. The native main-feed composer now publishes through the Backend's idempotent `POST /api/social/posts` route. It supports text and optional public-image uploads/attachments through Backend-owned media APIs. Post creation commits before media uploads and attachments; if a later media step fails, the client explicitly reports that the text post was published with incomplete media and attempts to delete unattached uploads. This is a deliberate partial-success flow, not an atomic post-plus-media transaction. It does not establish private-media/CDN authorization readiness, which still requires cross-repository staging tests. Profiles and complete graph flows, messaging/E2EE/calls, stories, video/live/TV, creator tools, commerce/wallet/M-Pesa, moderation/admin, federation UI, offline behavior, accessibility, deep links, push, and full integration tests remain open. Each feature must be implemented against a verified Backend contract before being marked complete.

## Migration acceptance gates

1. Every legacy client user-facing route has a native equivalent or an explicitly approved retirement.
2. No Supabase SDK/import/env/URL/Edge Function/database operation remains in the Flutter client.
3. No Upstash/Redis dependency is introduced in the client.
4. All authenticated operations use Testagram native access tokens and Backend authorization.
5. Backend, Algorithm, Data Centre, Federation and CDN integration contracts pass across the six runtime repositories, with API contract-governance checks.
6. `flutter analyze`, `flutter test`, Android debug/release builds and real-device smoke tests pass.
7. Existing legacy client data, deep links, app identity/signing and user sessions are migrated safely before retiring the old client.
8. legacy client is not deleted or archived until the native client reaches verified feature parity and production cutover is approved.


## Current native migration tranche

The client now talks to verified first-class Backend routes:

- `GET /api/feed/home` — authorized home timeline, Following filter and opaque cursor pagination.
- `GET /api/social/posts/{id}/interaction-summary` — viewer-specific like/repost/bookmark state and counters.
- `POST|DELETE /api/social/posts/{id}/reaction` — reaction lifecycle.
- `POST|DELETE /api/social/posts/{id}/reposts` — repost lifecycle.
- `POST|DELETE /api/social/posts/{id}/bookmarks` — bookmark lifecycle.
- `GET|POST /api/social/posts/{id}/replies` — reply listing and creation.
- `GET /api/search` — people and post discovery.
- `GET|POST|DELETE /api/social/follows...` — follow state and follow/unfollow.
- `GET /api/social/notifications` and `POST /api/social/notifications/{id}/read` — notifications.
- `GET|POST /api/threads` and dedicated thread interaction endpoints — separate thread product surface.

The Flutter client must use Backend-owned Fediverse endpoints for every signed-in interaction; it must never call the Federation private or public protocol API directly and must not request a separate Mastodon password/session. The Testagram native session is the only supported Flutter login.

The Flutter CI runs `tool/check_dependency_boundary.dart`, which fails if Supabase, Upstash or Redis references are introduced into `lib/`, `test/`, platform/tooling source, `pubspec.yaml`, environment files, or the resolved `pubspec.lock`. Do not weaken or remove this check to make a build pass.

## Explicitly not migrated yet

- **Main-feed text publishing is implemented, but staging acceptance remains open.** The native composer calls the Backend's idempotent `POST /api/social/posts` route and refreshes `GET /api/feed/home`. Widget tests verify request shape, Testagram native bearer transport and the idempotency header; they do not prove the deployed Backend, PostgreSQL or media-provider integration.
- **Public-image attachment is implemented as a sequential, partial-success flow, not an atomic transaction.** Flutter creates the text post first, uploads each image through `POST /api/media/upload-intent` → bounded `PUT /api/media/upload` → `POST /api/media/complete`, waits for `status=ready`, then attaches each verified key. If upload/attachment fails after post creation, the text post remains published and the UI reports that partial success; unattached uploaded objects are best-effort deleted and the Backend janitor remains the recovery mechanism. Only public posts currently allow photo attachments. This is not evidence of three-provider replication or CDN authorization in staging.
- **Media lifecycle production acceptance remains open.** The Backend media endpoints and Flutter client transport exist, but real Instabox/R2/B2 read-back, checksum verification, outage/repair, private-media authorization, CDN cache isolation/purge, and physical Android/web upload journeys must pass before enabling the fresh media path.
- Profile read/update, direct messages, voice/video calls, wallet and M-Pesa, TV studio, creator/advertising, admin/moderation and federation: no feature is marked complete merely because a legacy route exists.


## Seven-repository Testagram integration

This repository is one component of a single Testagram product. The shared ownership map, runtime request flow, security boundaries, hostname ownership and release gates are maintained in the [Testagram API integration control plane](https://github.com/Trendyzima/testagram-api). That repository is build-time contract governance only; it is not a runtime gateway.

| Repository | Responsibility |
|---|---|
| [Flutter Client](https://github.com/Trendyzima/testagram-flutter-client-) | Native Android/web UI and public Backend transport |
| [Backend](https://github.com/Trendyzima/Testagram-backend-) | Canonical identity, sessions, authorization, PostgreSQL and public APIs |
| [Data Centre](https://github.com/Trendyzima/Testagram-data-centre-) | Private infrastructure, storage, processing, backups and restore |
| [CDN](https://github.com/Trendyzima/cdn-) | Authorized media byte delivery, edge cache and streaming transport |
| [Federated Content](https://github.com/Trendyzima/federated-content) | ActivityPub/WebFinger protocol state and remote delivery |
| [The Algorithm](https://github.com/Trendyzima/the-algorithm) | Private ranking of Backend-authorized candidates |
| [Testagram API](https://github.com/Trendyzima/testagram-api) | OpenAPI, private contracts, SDKs, immutable source pins and compatibility CI |

**This repository's boundary:** Native Android/web presentation, navigation, device features and public Backend API transport.

**Contract entry points:** [Public API contract](https://github.com/Trendyzima/testagram-api/blob/main/contracts/openapi/testagram-v1.yaml) · [Dart client SDK](https://github.com/Trendyzima/testagram-api/tree/main/packages/dart)

**Shared integration references:** [Seven-repository ownership and request flow](https://github.com/Trendyzima/testagram-api/blob/main/docs/architecture/service-ownership.md) · [Locked end-to-end acceptance gates](https://github.com/Trendyzima/testagram-api/blob/main/docs/integration/locked-seven-repository-acceptance.md) · [Machine-readable service registry](https://github.com/Trendyzima/testagram-api/blob/main/contracts/registry/services.json)

Keep the ownership boundaries intact: Flutter calls only the public Backend API and approved media URLs; Backend remains the authority for user identity and product authorization; Data Centre owns storage mechanics; CDN transports bytes but does not authorize access; Federation owns protocol state but not local accounts or canonical posts; Algorithm ranks but does not authorize or hydrate product records. Never place private service credentials, database credentials or storage-provider keys in client code.


## Owner-approved six-repository runtime correction

The authoritative integration boundary is [docs/SIX_REPOSITORY_INTEGRATION.md](docs/SIX_REPOSITORY_INTEGRATION.md). This supersedes the historical multi-runtime dependency list above: Flutter calls only Main's Cloudflare Worker API; public media uploads go through Main's shared Blogger coordinator; Blogger stores the canonical public binary. This client does not require a separate Go Backend, Data Centre, CDN upload service or object store.
