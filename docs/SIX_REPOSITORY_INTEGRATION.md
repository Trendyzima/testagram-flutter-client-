# Six-repository Flutter integration

The Flutter client is presentation and device UX only. Main (`Trendyzima/blogger-and-GitHub-`) is the sole product/runtime, identity, authorization, publishing and media lifecycle authority.

## API and media boundary

All product API requests, public video discovery, upload preparation, Blogger reconciliation and verified playback resolution must go through **only the Cloudflare Worker** in Main. Flutter does not call Blogger REST with member credentials, D1, a separate backend, the CDN repository, object storage, or YouTube upload APIs.

Blogger is the canonical binary host for public member images and videos. Each member uses their own connected Blogger blog. D1 stores ownership and verified media-reference metadata only.

## Playback

- `BloggerVideoFeedScreen` consumes Main's `/api/public/videos` and `/api/public/blogger-video` endpoints.
- Direct Blogger CDN URLs are accepted only with Main's byte-range verification and use Flutter `video_player` / Android ExoPlayer.
- Opaque `www.blogger.com/video.g?token=...` URLs remain exact and use Blogger's native player in a constrained WebView.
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

The public Blogger video feed/player is implemented on the integration branch. The Flutter Google OAuth/session bridge and native Blogger image/video publishing composer still need end-to-end implementation before the app can claim complete publishing fusion. Until then, the web composer remains the supported Blogger video editor handoff. Real Android device and Blogger account acceptance are mandatory before production promotion.


## Automatic Blogger account onboarding

The native app consumes the Main-owned automatic Blogger onboarding state. On a newly created Testagram account, Main marks `auto_connect_pending`; Flutter starts `POST /api/mobile/blogger/authorization/start` using its opaque Main bearer token. Main holds the PKCE verifier and Google/Blogger provider tokens. The callback returns to the existing `testagram://oauth/callback?flow=blogger` app link. If no blog exists, the inbox explains how to create one; when the app resumes, Flutter refreshes the complete Blogger blog list and synchronizes newly created blogs automatically. Notification taps open the Blogger account flow or Blogger creation page. Flutter never calls Blogger APIs directly.
