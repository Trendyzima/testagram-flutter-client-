> **HISTORICAL / SUPERSEDED.** This six-repository inventory is retained only for old links. The current architecture is the ten-node fusion mesh (nine core repositories plus supporting Data Centre). Use [`TESTAGRAM_INTEGRATION.md`](../TESTAGRAM_INTEGRATION.md) and Main's [`REPOSITORY_FUSION_MESH.md`](https://github.com/Trendyzima/blogger-and-GitHub-/blob/main/docs/REPOSITORY_FUSION_MESH.md) for current ownership and integration rules.

# Six-repository Flutter integration

The Flutter client is presentation and device UX only. Main (`Trendyzima/blogger-and-GitHub-`) is the sole product/runtime, identity, authorization, publishing and media lifecycle authority.

## API and media boundary

All product API requests, public video discovery, upload preparation, Blogger reconciliation and verified playback resolution must go through **only the Cloudflare Worker** in Main. Flutter does not call Blogger REST with member credentials, D1, a separate backend, the CDN repository, object storage, or YouTube upload APIs.

The Dart SDK in `Trendyzima/testagram-api` is the shared transport and typed contract for Main-backed product routes. Reels discovery (`/api/public/videos`), verified player resolution (`/api/public/blogger-video`), engagement, reactions, reposts and comments all use that SDK through `MainBloggerApi`/`BackendApi`; the video feed screen does not create a parallel raw-HTTP transport. Public video reads remain unauthenticated as specified by OpenAPI, while social actions use the member's Main access token.

Blogger is the canonical binary host for public member images and videos. Each member uses their own connected Blogger blog. D1 stores ownership and verified media-reference metadata only.

## Playback

- `BloggerVideoFeedScreen` consumes Main's `/api/public/videos` and `/api/public/blogger-video` endpoints, paginates the public Blogger inventory as members swipe, and renders each creator's post body as the Reels caption.
- Blogger Reels use the canonical Blogger post URL as the Testagram `postKey`; likes, reposts, engagement counts and comments use the centrally contracted Dart SDK methods from `Trendyzima/testagram-api`, which call Main's `/api/reactions`, `/api/reposts`, `/api/feed/engagement` and `/api/comments` routes. No duplicate social post or media record is created by the player.
- Direct Blogger CDN URLs are accepted only with Main's byte-range verification and use Flutter `video_player` / Android ExoPlayer.
- Opaque `www.blogger.com/video.g?token=...` URLs remain exact and use Blogger's native player in a constrained Android WebView or an inline web iframe.
- YouTube is not an upload, storage, native player or fallback dependency.
- Legacy HLS/video-manifest screens are migration-only and are not routed from MainShell.

## Six repositories

1. Main: sole runtime and media lifecycle.
2. Flutter: native client and playback.
3. API: schemas/OpenAPI/SDKs only.
4. Actions Rank: cross-repository CI and immutable source pins only.
5. Federation: ActivityPub protocol library; public verified Blogger references only.
6. CDN: Blogger-origin compatibility tests only, not a deployed media service.

## Current mobile integration gates

The public Blogger video feed/player, Main-backed Google OAuth/session bridge, and member-owned Blogger publishing composer are implemented on Flutter mainline. The composer supports text publishing, verified image ingestion, and a video handoff to the exact member-owned Blogger draft; it resumes with automatic reconciliation when the app returns from Blogger, with manual status/sync retry retained. The video binary is still uploaded in Blogger's supported native editor—Flutter must never claim that selecting a local file or creating a draft uploaded the binary. Production readiness remains unproven until real Android device and real Blogger-account acceptance pass.
