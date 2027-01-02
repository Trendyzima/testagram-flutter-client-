# TESTAGRAM-FLUTTER — native client

## Purpose in the Testagram ecosystem

The Android/mobile application: native navigation, device media selection, secure session handoff, profile and social UX, video playback, notifications and API client behavior. It consumes the Main API and presents the same unified Testagram product on mobile.

**Boundary:** It is a client, not a backend. It must not own production identity, Blogger OAuth grants, canonical feeds or a separate data store.


## Authoritative ten-repository fusion architecture

This current contract supersedes older README references to six, seven, eight or nine repositories as a complete integration inventory. All ten listed repositories are authoritative platform organs. Data Centre is auxiliary conformance support outside the ten and is not a platform organ or mesh receiver.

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
| Testagram-backend- | Optional bounded Blogger video-feed metadata ingestion/staging worker and signed hybrid Blogger publishing relay | Narrow VPS relay; no identity authority, D1 writes or persistent post/token storage |
| Federated Content | Go reference implementation for signed ActivityPub inbox/outbox processing and delivery-state conformance | Reference/conformance only; no independent production runtime or local identity authority |

### Auxiliary conformance support

`Trendyzima/Testagram-data-centre-` may provide optional read-only lifecycle and recovery fixtures, but it is outside the authoritative ten, is not a mesh receiver and must not be counted toward ten-node acceptance.

### Main-owned video feed and playback

Main owns member identity, Blogger OAuth grants, connected-blog ownership, feed discovery, public visibility, the durable D1 video catalogue, feed APIs and deployment. The optional Backend worker is only a metadata discovery accelerator; Flutter never calls it directly.

1. Main selects candidates only from explicitly connected member-owned Blogger blogs and applies privacy, ownership, moderation and publication checks.
2. The optional Backend worker may return bounded public Blogger feed metadata. Its output is untrusted; Main re-fetches the exact Blogger post with that member's OAuth grant and verifies ownership, canonical URL, LIVE status, native-video classification and idempotency before admission.
3. Blogger remains the canonical binary host for member-owned public videos. D1 stores durable metadata and stable pagination keys, not video bytes.
4. Flutter consumes only Main's documented public video/feed APIs. Verified direct Blogger CDN URLs use native Android playback when byte-range support is confirmed; opaque video.g references use Blogger's own player.
5. When the optional worker is unavailable, previously verified feed entries remain available. New discovery waits for Main's next successful sync; playback continues to use the canonical Blogger source.
6. Federation carries eligible public activity references; ranking may reorder only Main-authorized candidate IDs; Community Notes adds separately attributed context and never edits source posts.

### Active-active Blogger publishing

The mobile client uses both publishing routes while preserving Main as the canonical identity, ownership, D1 receipt and feed authority.

- **Route 1 — hybrid:** Flutter -> Main/Cloudflare -> signed Instabox VPS relay -> the member's own Blogger blog.
- **Route 2 — direct:** Flutter -> Google Sign-In/Google Blogger OAuth -> the member's own Blogger API. The actual Blogger write and duplicate-preflight requests bypass Cloudflare and the VPS.
- The client first attempts Route 1. It invokes Route 2 after a definitive pre-provider hybrid admission or relay failure, or resumes Route 2 when Main's D1 ledger says the same operation is already direct-owned. It never races an ambiguous hybrid result or switches transports to bypass a Blogger-provider quota.
- Both routes use the exact same Idempotency-Key and Blogger customMetaData.blueskiPublishKey. The key and exact text composer payload are saved in Android secure storage before any provider write. The direct route completes a paginated Blogger duplicate preflight before one insert; ambiguous results retain the same operation key.
- After Blogger confirms a direct publication, the mobile client sends only blogId, postId and the same operation key to Main's /api/posts/direct-reconcile endpoint. Main verifies the exact Blogger post and commits the canonical D1/feed receipt. If Main is temporarily unavailable, the client preserves the operation key and exact composer content and exposes a safe resume/reconciliation action after an app restart.
- Before direct publishing, the app obtains a fresh Google ID token, verifies it with Google's tokeninfo endpoint, and compares its subject and verified email with the linked Google identity and selected writable blog returned by Main. It then requests the Blogger scope. The short-lived Blogger access token remains in memory and is sent only to Google Blogger APIs.
- Route 2 currently covers published posts without sourceMediaAssetId. Media-draft finalization and workflows requiring a verified registered media asset remain on Route 1 until a direct equivalent is implemented. This is deliberate; never drop media to force a fallback.
- Blogger API quota is shared by both routes. Switching to direct transport cannot bypass a Blogger-provider quota or rate limit.

**Android build configuration:** register the Android application ID and signing SHA-1 fingerprint in the same Google Cloud project as the linked Blogger OAuth identity. Supply the public OAuth web/server client ID at build time using `--dart-define=GOOGLE_SERVER_CLIENT_ID=...`. The protected native store-release workflow reads this value from the `GOOGLE_SERVER_CLIENT_ID` repository variable and refuses a signed production or internal-QA build when it is missing or malformed. This is a public client ID, not a client secret. If it is absent from an ordinary development build, direct Route 2 fails closed; do not embed a client secret in the APK.

### Mobile client safety

- Never call the optional VPS worker directly or embed its hostname, credentials or temporary URLs in the app.
- Never store Blogger OAuth client secrets, refresh tokens, D1 credentials or Cloudflare tokens in the client.
- Never upload member media bytes to the staging worker or treat it as a permanent media origin.
- Preserve Main's privacy, visibility, block, moderation and audience decisions. Do not expose a post or media reference merely because a URL is reachable.
- Respect bounded retries, timeouts and pagination. If discovery is delayed, keep already verified feed entries usable.
- Keep device playback native for verified direct Blogger media and preserve the exact opaque Blogger video.g URL when Blogger's own player is required.

### Integration acceptance

Prove Main-authorized candidate IDs; member/blog ownership and visibility; stable pagination; Blogger-native playback and byte-range behavior; opaque video.g player recovery; cold/warm mobile OAuth callbacks; refresh rotation and replay revocation; both Blogger publishing routes, direct Google subject/email verification, same-key duplicate reconciliation, provider-quota behavior and hybrid pre-provider failover; and continued access to previously verified feeds when the optional worker is stopped. A green Flutter build alone does not prove live Blogger publishing or physical-device playback.

**This repository owns:** Android/mobile navigation, presentation, device permissions, local media selection, secure client-side session handling, feed UX, native playback and resilient pagination.

**Video integration:** consume only Main's documented public video/feed APIs; use verified direct Blogger media with native playback when supported; preserve Blogger's exact opaque video.g player URL when that is the valid provider reference; handle cold starts, transient source failures, retryable reads and pagination. Never call the optional VPS worker directly or embed its credentials/URLs in the app. Authentication follows Main's reviewed mobile OAuth/session contract.

---

# Testagram Flutter Client

The native Android/mobile client for Testagram. This repository owns device UX, navigation, local media selection, native playback and client-side state. It is not a second backend and does not own identity, Blogger publishing, social records, ranking, federation or media bytes.

## Historical six-repository baseline (superseded by the ten-node fusion mesh)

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

The production entrypoint defaults to MainMobileAuthClient and MainBloggerShell/MainBloggerApi. Its supported surface includes account/auth, public feed, explore/search, Blogger text/image/video publishing, video playback, notifications and read-only message metadata. Secure message sending/body access, calls, wallet, federation controls and other advanced modules remain disabled until their E2EE/API contracts are implemented and accepted end to end. The alternate NativeAuthClient/BackendApi path is not the default production route; do not expose its registered-only operations until they are reviewed in testagram-api and implemented by Main.

Archived HLS/video-manifest client screens are inactive and are not part of the new mobile product. They must not be routed from main navigation or reintroduced as a parallel publishing or storage pipeline.

## Download Android CI artifacts

The latest verified Android CI run on `main` is [Flutter client CI #2444](https://github.com/Trendyzima/testagram-flutter-client-/actions/runs/52623133409) (commit `49da88197e04a3f8fd42d48a262f03f30b482be1`, 2026-12-29). Its analysis, tests, Android builds, temporary QA signing verification and artifact uploads completed successfully.

Download the generated ZIP artifacts from GitHub Actions:

| Android artifact | Download | Intended use |
|---|---|---|
| Debug APK | [Download debug APK artifact](https://github.com/Trendyzima/testagram-flutter-client-/actions/runs/52623133409/artifacts/18189010511) | Development and debugging |
| Release-mode QA APK/AAB | [Download release QA artifacts](https://github.com/Trendyzima/testagram-flutter-client-/actions/runs/52623133409/artifacts/18186779127) | QA only; not production-signed |
| Temporarily signed internal-QA APK/AAB | [Download signed internal-QA artifacts](https://github.com/Trendyzima/testagram-flutter-client-/actions/runs/52623133409/artifacts/18187869045) | Internal installation/testing only; signed with an ephemeral QA key |

**Important:** These are GitHub Actions artifacts, not permanent public downloads. You may need repository access to download them, and GitHub automatically expires them (the temporary signed QA artifact expires 2027-01-05; the other two expire 2027-01-12). The temporary QA signing key is not the production upload key. None of these artifacts is evidence of a Google Play production release. Use the protected native store-release workflow for a production-signed AAB after its production readiness gates pass.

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
