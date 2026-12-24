# TESTAGRAM-FLUTTER — native client

## Purpose in the Testagram ecosystem

The Android/mobile application: native navigation, device media selection, secure session handoff, profile and social UX, video playback, notifications and API client behavior. It consumes the Main API and presents the same unified Testagram product on mobile.

**Boundary:** It is a client, not a backend. It must not own production identity, Blogger OAuth grants, canonical feeds or a separate data store.


## Testagram's current ten-node fusion architecture (nine core repositories plus one supporting node)

This current contract supersedes older README references to six, seven, eight or nine repositories as a complete integration inventory. Nine repositories own the core product/integration roles; Data Centre is the tenth supporting node in the shared CI and conformance mesh.

| Repository | Responsibility | Runtime boundary |
|---|---|---|
| blogger-and-GitHub- | Main webapp, sole production API, identity, authorization, D1 video catalogue, feeds, Blogger integration and releases | Sole product runtime |
| testagram-flutter-client- | Android/mobile UX, device media selection, native playback and client state | Client only; consumes Main APIs |
| testagram-api | Versioned API contracts, event schemas, OpenAPI, SDKs and compatibility rules | Contract authority; no runtime |
| actions-rank | Cross-repository CI, compatibility checks and offline ranking evaluation | GitHub Actions control plane |
| federation | ActivityPub/WebFinger protocol primitives and serialization | Library; Main owns execution and identity |
| cdn- | Media-origin compatibility, HTTP range, cache and playback conformance tests | Compatibility tooling; no canonical media store |
| the-algorithm | Deterministic ranking logic, research and offline evaluation | No independent public ranking runtime |
| communitynotes | Community context/notes methodology, scoring research and offline evaluation | Main owns notes and moderation state |
| Testagram-backend- | Isolated temporary InstaBox video-discovery/validation worker and reusable ingestion logic | Optional bounded worker; not a second product backend |
| Testagram-data-centre- | Data lifecycle, migration, retention, deletion, recovery, privacy and resource-boundary conformance | Supporting CI/conformance node; no production runtime |

### Unified video ingestion and delivery

The optional InstaBox worker reads only public Blogger feed metadata for explicitly connected member-owned blogs. Custom-domain Blogger blogs remain supported through Main's normal synchronization path.

1. Main is authoritative for member identity, Google/Blogger grants, connected blog IDs, ownership, public visibility, the durable D1 video catalogue, feed APIs and deployment.
2. Main schedules bounded jobs for the optional dedicated worker in Testagram-backend-. The worker reads public Blogger metadata only for explicitly connected member-owned blogs; it does not own users, sessions, social records or the permanent catalogue. Actions Rank performs CI and offline evaluation, not production ingestion.
3. Worker results use a versioned Testagram API contract. Main independently re-fetches the exact Blogger post using the member's own OAuth grant and verifies the ownership ledger, connected blog, public visibility, canonical URL, LIVE status, native-video classification and idempotency before durable promotion.
4. Blogger remains the canonical binary host for public Blogger videos. D1 stores durable metadata and stable pagination keys, not video bytes. No temporary worker URL may enter a public feed.
5. The webapp and Flutter consume Main's public video/feed APIs. CDN and Flutter tests verify byte-range playback, seeking, buffering and Blogger's native video.g player.
6. Federation carries eligible public activity references without copying media. Ranking can reorder only Main-authorized candidate IDs. Community Notes adds separately attributed context and never silently edits source posts.
7. When InstaBox is idle or unavailable, previously indexed feed entries remain available. New discovery waits for the next successful run. Playback still depends on the canonical Blogger source being reachable.

### InstaBox resource and lifecycle policy

- Run only a dedicated video-ingestion workload, not the retired general-purpose Go API/PostgreSQL/MinIO stack.
- Wake only for real bounded jobs; no artificial keepalive probes or endless resume loops.
- Enforce job deadlines, concurrency limits, download byte caps, CPU/memory limits, disk watermarks, per-job scratch directories, log rotation and cleanup on success, failure, timeout and restart.
- Persist checkpoints and accepted metadata outside the worker before deleting scratch data. Never delete persistent databases, volumes or user media during cleanup.
- Allow provider auto-pause after each bounded batch. Main's durable admission is capped at six jobs per rolling hour and a 30-minute per-blog cooldown. D1 candidate queue is capped at 500 pending metadata rows with a four-hour TTL; verification is limited to ten candidates, concurrency five and five-second requests. The worker has a separate ceiling of 12 jobs/hour and a 15-minute per-blog cooldown. Provider idle pauses are respected; no keep-alive traffic or wake loops are used. Disposable-machine deletion is allowed only after proving no durable state is stored on that machine.
- Keep secrets in approved GitHub Actions/Worker secret stores. Never put InstaBox credentials, Google grants or service tokens in client code, logs or committed files.
- Existing authentication, member-owned Blogger ownership and canonical production domains remain unchanged.

### Integration acceptance

Prove duplicate-safe discovery; Main-side ownership and visibility enforcement; durable feed availability while InstaBox is stopped; stable pagination; transient-fetch recovery; cleanup after success and crash; resource-limit enforcement; Blogger-native playback and HTTP range behavior; and no authentication regression. A green repository build alone is not system acceptance.

**This repository owns:** Android/mobile navigation, presentation, device permissions, local media selection, secure client-side session handling, feed UX, native playback and resilient pagination.

**Video integration:** consume only Main's documented public video/feed APIs; use verified direct Blogger media with native playback when supported; preserve Blogger's exact opaque video.g player URL when that is the valid provider reference; handle cold starts, transient source failures, retryable reads and pagination. Never call InstaBox directly or embed its credentials/URLs in the app. Authentication remains untouched.

---

# Testagram Flutter Client

The native Android/mobile client for Testagram. This repository owns device UX, navigation, local media selection, native playback and client-side state. It is not a second backend and does not own identity, Blogger publishing, social records, ranking, federation or media bytes.

## Historical six-repository baseline (superseded by the nine-repository architecture)

- **`Trendyzima/blogger-and-GitHub-` — TESTAGRAM-MAIN:** sole production application/runtime, Worker/D1, member identity, authorization, Blogger publishing, media ownership/index, feeds and release authority.
- **This repository — TESTAGRAM-FLUTTER:** native client, device permissions and playback. It consumes Main's public API and the shared media contract.
- **`Trendyzima/testagram-api` — TESTAGRAM-API-CONTRACTS:** versioned OpenAPI, schemas, SDKs and compatibility checks. It is not a runtime gateway.
- **`Trendyzima/actions-rank` — TESTAGRAM-ACTIONS-RANK:** immutable source pins and cross-repository CI assertions. It is not a product runtime.
- **`Trendyzima/federation` — TESTAGRAM-FEDERATION:** reusable ActivityPub protocol primitives. Main owns production identity, persistence and delivery.
- **`Trendyzima/cdn-` — TESTAGRAM-CDN-COMPAT:** Blogger-origin delivery fixtures and range/cache/authorization compatibility tests. It is not a permanent media origin or required byte proxy.

## Canonical media and playback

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
