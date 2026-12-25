# Main Worker mobile integration contract

Status: implemented on the current Flutter mainline; production acceptance remains pending.

## Contract owner

Main repository: `Trendyzima/blogger-and-GitHub-`. Flutter is a public API consumer. Main's Worker and D1 remain authoritative for account identity, session validation, connected blogs, posts, media ownership, publication and feed data.

## Mobile OAuth

Registered callback: `testagram://oauth/callback`.

1. Flutter creates a cryptographically random PKCE verifier and state, persists both using platform secure storage, and derives the S256 challenge.
2. Flutter opens Main `GET /auth/google/mobile/start?state=...&code_challenge=...&redirect_uri=...` in the system browser.
3. Main validates the state/challenge/redirect, performs Google OAuth using Main's existing server-side Google client and its own Google PKCE verifier, then validates the returned Google identity using the existing Main flow.
4. Main issues a random 90-second authorization code, stores only its hash, and binds it to the app's PKCE challenge and exact redirect URI.
5. Main redirects to the custom-scheme app callback with code and state. Flutter validates the saved state and exchanges the code at `POST /api/mobile/auth/exchange`.
6. Main atomically consumes the code and returns a 15-minute access token and 30-day rotating refresh token.
7. Flutter keeps access token in memory and stores only the refresh token in secure storage. On app restart, refresh is required before API access.
8. `POST /api/mobile/auth/refresh` consumes each refresh token once. Replay revokes the affected mobile session. `POST /api/mobile/auth/logout` revokes the device session and its refresh credentials.

The Android generated manifest is modified by `tool/configure_native_push_platforms.py` to register the exact callback. Cold-start and warm-start callbacks must both pass on a real device.

## Main API usage

| Operation | Main route | Flutter behavior |
|---|---|---|
| Account and connected blogs | `GET /api/me` | Uses authenticated Main bearer session |
| Unified public feed | `GET /api/public/posts` | Parses Blogger Atom-compatible feed entries |
| Refresh owned blogs | `POST /api/blogs/refresh` | Refreshes Main's connected-blog list |
| Text post | `POST /api/posts` | Sends `blogId`, `title`, `content`, `labels`, `draft:false` |
| Media draft | `POST /api/media/upload-session` | Creates an owned Blogger draft with idempotency key |
| Media reconciliation | `POST /api/media/draft-sync` | Verifies the selected Blogger draft and registers Blogger media assets |
| Final media post | `POST /api/posts` | Includes the verified Blogger media URL and `sourceMediaAssetId`; Main updates the same draft and publishes |

Flutter must never report media success based only on a selected local file or an upload-session response. It waits for Main's draft-sync to return a verified Blogger media asset, then for Main's publish endpoint to reconcile the canonical post.

## Blogger media handoff

Blogger's native editor is the binary upload authority for this mobile flow. For photos, Flutter sends JPEG/PNG/GIF image bytes (maximum 3 MB) to Main's `POST /api/media/upload` Mail2Blogger route with an idempotency key. The creator must first authorize Gmail `gmail.send` and confirm Blogger's Save emails as draft posts setting in Testagram Settings. Main sends the image through the creator's authorized Gmail-to-Blogger path; Flutter polls upload status until Main discovers the Blogger draft. For native video, Flutter creates a metadata-only Blogger draft and opens that exact draft in the Blogger editor. The user selects the video in Blogger, inserts it and saves the draft. When the user returns to Testagram, Flutter automatically attempts to synchronize that exact draft; the user can retry status/synchronization manually if Blogger has not finished saving. Main verifies the provider post, connected-blog ownership and native video reference, registers the asset and links it to the exact Blogger post. The app must never treat local file selection, opening the editor or a draft response as proof that video bytes were uploaded.

The final post uses the same Blogger draft via `sourceMediaAssetId`. The content markup is restricted to Main's allowlisted tags and verified Blogger media URLs. Native video embeds use `https://www.blogger.com/video.g?token=...`; the Flutter feed renders these in an Android WebView with a strict HTTPS host allowlist.

The current mobile composer handles one media asset per post. Multiple-photo batches and native in-app Blogger account connection remain follow-on work. The current Main-backed shell is deliberately limited to feed, account and Blogger publishing; legacy messaging/calls, wallet, discovery, federation settings and other feature modules still require individual Main API contract migrations before they can be re-enabled. Do not claim those capabilities are complete.

## Verification matrix

| Check | Evidence required |
|---|---|
| Main Worker compile/typecheck | Main PR checks green |
| D1 schema | `mobile_auth_codes`, `mobile_sessions`, `mobile_refresh_tokens` exist in the target staging D1 |
| OAuth | Real Google account, callback state, PKCE exchange and no provider token in app |
| Session | Access expiry, refresh rotation, replay rejection, logout revocation |
| Account binding | Only blogs returned by Main for the authenticated Google subject are selectable |
| Feed | Flutter reads Main unified public feed and preserves creator/post URLs |
| Text publish | Real Blogger post appears in Blogger and Main public feed |
| Photo/video | Native editor upload, exact draft synchronization, verified media asset, final publish with same draft |
| Playback | Real Blogger player renders inline; seek/fullscreen and navigation recovery tested |
| Android | `flutter analyze`, `flutter test`, debug APK, QA release APK and AAB; then real-device staging |
| Production | Main release workflow only, followed by domain/Worker/Blogger/monitoring checks |

Mocked client tests and static source assertions do not replace the real-account acceptance tests.


## Blogger binary origin and Cloudflare metadata contract

For creator-authored public images and videos, the connected member-owned Blogger blog is the only binary store and playback origin. Main Worker and Cloudflare D1 own authorization and the metadata catalogue; the client receives verified Blogger URLs, media IDs, MIME type, byte count, dimensions/duration and lifecycle status. D1 never stores media bytes.

- Flutter preserves canonical HTTPS Blogger CDN URLs and rejects API, custom CDN, R2, B2 and arbitrary external hosts as media origins.
- Native Blogger player URLs remain opaque provider-owned player references and are handled by the dedicated Blogger video client, not rewritten into a media proxy URL.
- The Main `/media/{id}` endpoint is a no-store redirect/reference compatibility path only; it is not a byte-serving endpoint.
- Upload status and media library responses identify `storage_provider: "blogger"`; a missing or different provider is a contract violation.
- The mobile app never uploads creator media to Cloudflare object storage or a shared Testagram Blogger account.
