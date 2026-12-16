# Testagram six-repository runtime integration contract

Status: active integration contract; production cutover is not yet authorized.

This contract replaces the legacy seven-organ/VPS/Data Centre/HLS architecture. The approved product is six repositories, one runtime authority, one public media pipeline, and no VPS.

## Repository ownership

| Repository | Sole responsibility | Must not become |
|---|---|---|
| blogger-and-GitHub- | Main Testagram frontend, Cloudflare Worker APIs, D1 metadata, authentication, Blogger OAuth, publishing, feeds, media verification and orchestration | A second Blogger account, central public media store, or YouTube-dependent player |
| testagram-flutter-client- | Android/iOS/web client, local UX and native playback; calls Main Worker contracts | A second API, video service, upload origin, or storage authority |
| actions-rank | Ranking contracts, evaluation fixtures and GitHub Actions validation | A production API, Worker, database or separate ranking service |
| testagram-api | OpenAPI, route inventory, generated SDK contracts and cross-repository validation | A runtime gateway or backend |
| federation | ActivityPub/WebFinger protocol library and conformance | A second identity authority, media store or public upload service |
| cdn- | Compatibility and delivery tooling only | A canonical media store, HLS/DASH video service, product API or VPS |

## Runtime and deployment

- Main Testagram is the only product runtime.
- GitHub Actions builds, tests and deploys the approved Cloudflare Pages/Workers targets.
- Cloudflare Workers and Pages provide the runtime; D1 stores product and media metadata.
- No VPS, Docker-hosted product backend, InstaBox machine, standalone Go backend, standalone Data Centre API, or always-on video service is part of the approved architecture.
- Actions Rank, Testagram API, Federation and CDN repositories do not deploy competing product runtimes.
- Production DNS and secrets must be verified against the authoritative Main repository before any cutover.

## Canonical public media pipeline

1. Every public upload surface (web composer, Flutter, profile, replies, pages, marketplace, messages where public, and imports) uses the same Main media coordinator and member identity.
2. The member must connect their own Google account and own Blogger blog. The platform's central blog is never a publishing destination.
3. Photos use the approved Blogger Mail2Blogger ingestion path; the upload job is reconciled against the exact Blogger draft/post.
4. Videos are prepared through the Main upload-session endpoint. The member completes the binary upload in Blogger's native editor; Testagram then synchronizes and verifies the exact post.
5. Blogger stores the canonical public image/video bytes and canonical post. Main stores ownership, idempotency, fingerprints, lifecycle, visibility and synchronization metadata only.
6. The shared public video inventory is GET /api/public/videos. It contains verified member-owned Blogger posts only.
7. Direct Blogger-hosted MP4/M4V/WebM/OGV/OGG files play in Testagram's native HTMLMediaElement or Flutter video_player. Signed Blogger video.g tokens remain in Blogger's native player. YouTube and Vimeo are not player providers, fallbacks, or required dependencies.
8. Federation sends activities and canonical public references; it never copies media bytes.
9. CDN compatibility tooling never becomes an origin, canonical store, HLS/DASH runtime or authorization authority.

## Private media boundary

Private-message or audience-restricted attachments are a separate product path, not public Blogger media. They must have encryption, recipient authorization, ownership checks, expiry and non-public cache policy. Flutter now refuses private byte uploads unless the server explicitly attests encrypted storage. Do not mark private attachments production-ready until end-to-end encryption and recipient-authorization acceptance passes.

## Native video player acceptance

- HTMLMediaElement is used for direct Blogger files on the web.
- Flutter video_player is used for direct Blogger files on native platforms, including scrubbing and buffering/error recovery.
- Only HTTPS Blogger-owned media hosts and supported media extensions are accepted as direct files.
- Blogger's signed video.g player is validated and kept on Blogger; Testagram does not proxy, rewrite or cache its token.
- YouTube/Vimeo URLs are not promoted into the native player or public Blogger video feed.
- Acceptance requires real Blogger-owned video playback on Android and web, including seeking, fullscreen where supported, buffering recovery and creator ownership verification.

## Cross-repository integration rules

- Main is the only product API authority. Flutter calls Main; Actions Rank and Testagram API are build-time contracts; Federation is called through Main; CDN is compatibility-only.
- No duplicate API route, upload pipeline, database, media store, background service or video service may be introduced in another repository.
- Cross-repository dependencies are pinned to immutable commit SHAs.
- CI permissions are least-privilege; secrets are never copied between repos or exposed to client builds.
- Every public media operation is idempotent and reconciled against Blogger before it appears as a verified asset.
- Do not claim success from a UI flag or JSON capability. Verify provider acceptance, ownership, integrity and playback.

## Current verified work and open acceptance

- Main's public video feed is Blogger-only and uses the shared public Blogger post inventory.
- Main's web player accepts Blogger native video.g embeds and direct Blogger media URLs; YouTube iframe messaging and YouTube/Vimeo embed resolution were removed.
- Flutter's public video feed consumes GET /api/public/videos and uses video_player for direct Blogger files; opaque Blogger player tokens open Blogger's own player.
- Flutter's old /api/video/* creator/HLS client was removed. Public uploads through the old alternate media endpoint are rejected; the mobile feed hands public-media publishing to the shared Blogger web publisher.
- Private Flutter media uploads fail closed unless encryption is attested.
- API OpenAPI and route inventory no longer publish the retired /api/video/* creator/HLS routes.
- Real account-backed Blogger upload, exact post synchronization, production Android playback, production web playback, range/seek and recovery tests remain acceptance work. Green CI does not prove those external-provider journeys.

## Release gate

1. All six repository PRs are reviewed against this contract.
2. Main, Flutter, Actions Rank, API contract and Federation CI pass; CDN compatibility tests pass.
3. Real Google OAuth and member-owned Blogger acceptance succeeds with photo and video posts.
4. Native web and Flutter players play the same verified Blogger media without YouTube.
5. Private media remains blocked until encryption and recipient authorization are proven.
6. Production deployment runs through GitHub Actions to Cloudflare, with post-deploy health checks and rollback.
7. No DNS cutover, VPS provisioning, container deployment or competing backend is introduced.
