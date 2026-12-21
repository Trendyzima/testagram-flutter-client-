# Testagram Flutter Client

The native Android/mobile client for Testagram. This repository owns device UX, navigation, local media selection, native playback and client-side state. It is not a second backend and does not own identity, Blogger publishing, social records, ranking, federation or media bytes.

## Nine-repository architecture

- **`Trendyzima/blogger-and-GitHub-` — TESTAGRAM-MAIN:** sole production application/runtime, Worker/D1, member identity, authorization, Blogger publishing, media ownership/index, feeds and release authority.
- **This repository — TESTAGRAM-FLUTTER:** native client, device permissions and playback. It consumes Main's public API and the shared media contract.
- **`Trendyzima/testagram-api` — TESTAGRAM-API-CONTRACTS:** versioned OpenAPI, schemas, SDKs and compatibility checks. It is not a runtime gateway.
- **`Trendyzima/actions-rank` — TESTAGRAM-ACTIONS-RANK:** immutable source pins and cross-repository CI assertions. It is not a product runtime.
- **`Trendyzima/federation` — TESTAGRAM-FEDERATION:** reusable ActivityPub protocol primitives. Main owns production identity, persistence and delivery.
- **`Trendyzima/cdn-` — TESTAGRAM-CDN-COMPAT:** Blogger-origin delivery fixtures and range/cache/authorization compatibility tests. It is not a permanent media origin or required byte proxy.
- **`Trendyzima/the-algorithm` — TESTAGRAM-ALGORITHM:** ranking research and deterministic offline components; no standalone Docker/VPS production service.
- **`Trendyzima/communitynotes` — TESTAGRAM-COMMUNITY-NOTES:** contextual notes/rating/scoring research; Main owns runtime records and authorization.

`Trendyzima/Testagram-backend-` is repository nine and the owner-reported existing Instabox backend migration source; migrate required responsibilities before retiring the VPS. It is not a target runtime. `Trendyzima/Testagram-data-centre-` remains supporting/legacy pending reconciliation.

9. **`Trendyzima/Testagram-backend-` — `TESTAGRAM-BACKEND-MIGRATION-SOURCE`:** existing Go/PostgreSQL source and owner-reported Instabox workload to inventory and migrate; not a target runtime.\n\n## Canonical media and playback

Blogger is the canonical binary host for Testagram-authored public images and videos. Each member uses their own connected, writable Blogger blog. D1 stores verified ownership and media-reference metadata only.

The production mobile video feed is `BloggerVideoFeedScreen` and calls Main's `/api/public/videos` and `/api/public/blogger-video` endpoints:

- Verified direct Blogger CDN URLs use Flutter `video_player` on Android (ExoPlayer), including native seeking, buffering, mute and fullscreen.
- If Blogger exposes only its opaque `www.blogger.com/video.g?token=...` player URL, the client preserves that exact URL and renders Blogger's own player in a constrained WebView. It never scrapes an MP4 URL.
- Direct native playback is accepted only when Main confirms byte-range support.
- YouTube is not an upload destination, storage provider, native player or fallback. Optional external source references are separate from the canonical Blogger video feed.

## Integration status

**Implemented on the current mainline:** Main-owned Google OIDC mobile sign-in with S256 PKCE, cold/warm callback handling, opaque access tokens and rotating refresh sessions; Main-backed account/feed access; text publishing to the authenticated member's own Blogger blog; image ingestion through that member's authorized Mail2Blogger path; Blogger-native video draft/editor handoff and exact draft synchronization; and the Main public Blogger video feed with native Android playback for verified direct Blogger CDN files and Blogger's own player for opaque video.g tokens; Main-owned native Blogger OAuth with PKCE; first-login Blogger inbox notices; no-blog setup guidance; and automatic blog rediscovery when the app resumes after Blogger setup.

**Still required before claiming full mobile acceptance:** shared typed media DTO adoption across the composer and feeds; multiple-photo batches; real-account Google OAuth and member-owned Blogger image/video publish/reconciliation tests; and physical Android verification of cold/warm callbacks, refresh rotation/replay revocation, logout, native seeking and Blogger token-player recovery. The staging video test is useful regression coverage, but it does not replace live provider/device acceptance.

The current Main-backed mobile shell deliberately limits its supported product surface to feed, account and Blogger publishing. Legacy messaging/calls, wallet, discovery, federation settings and other modules must not be treated as complete until each is migrated to reviewed Main API contracts and accepted end to end.

The previous HLS/video-manifest client screens remain only as legacy migration code and are no longer routed from the main mobile navigation. They must not be reintroduced as a parallel publishing or storage pipeline.

## Local validation

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

For real-device Blogger video acceptance, provide:
- `TESTAGRAM_STAGING_MAIN_WORKER_URL`
- `TESTAGRAM_STAGING_BLOGGER_POST_URL` (the newest public Blogger video in the fixture feed)
- `TESTAGRAM_STAGING_VIDEO_TITLE`

Then run the Android integration test:

```bash
flutter test integration_test/video_feed_staging_test.dart -d <android-device-id> \
  --dart-define=TESTAGRAM_STAGING_MAIN_WORKER_URL=https://staging.invalid \
  --dart-define=TESTAGRAM_STAGING_BLOGGER_POST_URL=https://<creator-blog>/2026/12/video.html \
  --dart-define=TESTAGRAM_STAGING_VIDEO_TITLE="Blogger video acceptance fixture"
```

A green Flutter build does not prove Blogger upload or playback. Record live-provider and device evidence separately.


## Main mobile OAuth and session bridge

The Android client authenticates through Main's PKCE-bound Google OAuth bridge. It does not hold Google provider tokens or client secrets. The app receives a short-lived Main access token and a rotating refresh token; the refresh token is stored in Android secure storage and access tokens remain in memory.

- `GET /auth/google/mobile/start` starts the PKCE-bound handoff.
- `testagram://oauth/callback` receives the one-time sign-in authorization code.
- `POST /api/mobile/blogger/authorization/start` starts a separately user-bound, encrypted, expiring PKCE Blogger authorization.
- `testagram://oauth/blogger/callback` receives only the validated Blogger connection status; the Worker stores provider tokens and discovers all writable blogs.
- `POST /api/mobile/auth/exchange` exchanges the code and verifier.
- `POST /api/mobile/auth/refresh` rotates the refresh token and revokes the session on reuse.
- `POST /api/mobile/auth/logout` revokes the device session.
- `GET /api/mobile/auth/session` returns the Main-authoritative member identity.

The OAuth bridge is implemented on the current mainline. Production acceptance still requires a real Android device, Google OAuth consent, live member-owned Blogger publishing, refresh-token replay rejection and session-revocation tests.
