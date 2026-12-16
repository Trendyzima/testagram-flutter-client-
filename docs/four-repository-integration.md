# Four-repository Flutter integration contract

Status: migration contract and verified gap register. Not a production release authorization.

Last reviewed: 2026-12-16.

## 1. Ownership

- `Trendyzima/blogger-and-GitHub-` — only production website/API/Cloudflare Worker+D1 authority; owns Google OAuth, authorization, Blogger-connected account discovery, member-owned publishing, feeds, social records, moderation, notifications, federation orchestration and production release.
- `Trendyzima/federation` — ActivityPub protocol primitives. Main remains the product authorization and production request authority.
- `Trendyzima/actions-rank` — GitHub Actions and cross-repository contract guard only; no runtime and no product ranking authority.
- `Trendyzima/testagram-flutter-client-` — Android/mobile presentation, device integrations and a client of Main's public API only.

No additional backend, CDN, data-centre, algorithm or API-control-plane repositories are part of this owner-approved four-repository scope. Do not import a stale seven-repository architecture from historical Flutter documentation.

## 2. Source inspection: current incompatibilities

The following were confirmed by reading the Main Worker, Main `wrangler.toml`, Flutter `NativeAuthClient`, Flutter `BackendApi`, Flutter `AppConfig` and the Flutter README.

| Concern | Main production source | Current Flutter client | Required resolution |
|---|---|---|---|
| API origin | Main `wrangler.toml` declares `api.flixnet.testagram.site` | Defaults to `api.testagram.site` | Align default to Main's declared origin; verify deployed DNS/TLS separately |
| Sign-in | Signed `flixnet_session` cookie and Google OAuth routes | `POST /api/auth/login`, bearer access/refresh tokens | Main-owned mobile OAuth + PKCE exchange; do not add parallel password identity |
| Signup | No matching mobile native signup route found in inspected Worker | `POST /api/auth/signup` | Keep registration unavailable in native client until Main contract exists |
| Refresh/revoke | Cookie-backed Main session lifecycle | `/api/auth/refresh` and bearer revocation calls | Define short-lived mobile session, rotation and revocation in Main |
| Feed | Blogger-backed `GET /api/public/feed` | `GET /api/feed/home` | Version and implement a Main mobile feed contract; preserve Blogger author/blog ownership |
| Publishing | Blogger-first `POST /api/posts` with Main session and connected blog | Flutter assumes `/api/social/posts` and independent upload lifecycle | Map composer to Main's connected-blog publishing orchestration; one canonical Blogger post |
| Media | Creator-owned Blogger media and Blogger-native video player | Flutter assumes generic media upload intents/keys and backend media lifecycle | Implement Main-owned media contract; never substitute a separate object store |
| Federation | Main Worker dispatches `/api/federation/*` through its own session and authorization | Flutter docs describe direct service boundaries but client must not call Federation | Main-mediated public API only |
| CI/release | Main owns production release | Flutter has its own Cloudflare Pages build/deploy docs | Flutter CI produces/test artifacts; Main alone authorizes production domains and deployment |

The Main Worker returns `/api/capabilities` values including Blogger image/video and combined text/media flags. These flags describe Main capabilities; they do not mean Flutter's unrelated endpoints are available or that real publishing has passed acceptance.

## 3. Required Main mobile contract

Before Flutter auth or publishing is switched on, Main must publish a versioned OpenAPI/schema contract and tests for:

1. OAuth authorization start using system browser, state and PKCE.
2. Google callback bound to the exact mobile transaction and redirect URI.
3. One-time, short-lived authorization-code exchange bound to the PKCE verifier, client and device; no reusable bearer token in a deep-link URL.
4. Rotating, revocable, scoped mobile session credentials; secure storage on Android; short-lived access token in memory; refresh replay detection.
5. Authenticated session introspection, sign-out and sign-out-all.
6. Connected Blogger blog listing scoped to the Google identity authenticated by Main.
7. Composer create/draft/publish/status endpoints for text, photos and native Blogger video; idempotency and reconciliation.
8. Feed pagination and post detail with canonical Blogger URL, creator identity, connected blog identity and media playback metadata.
9. Error taxonomy, retryability, rate limits, upload bounds and partial/failure semantics.

Email equality is not sufficient proof to link an account. Google OAuth subject and Main's verified identity/authorization must drive the association.

## 4. Flutter cleanup and migration

- Keep the native UI and reusable device components, but replace the parallel auth transport only after Main's mobile bridge is implemented and tested.
- Remove or retire unused screens, routes, models and dependencies in measured slices; do not mass-delete feature code based only on a stale route count.
- Replace the stale README and seven-repository runtime narrative with this four-repository ownership model.
- Keep API paths in one typed client layer; add contract fixtures generated from Main's versioned schema.
- Ensure all requests use the single configured Main public API origin. Do not add private service URLs.
- Do not use mocked success for unavailable backend capabilities. Render an explicit unsupported/unavailable state.
- Preserve Android application ID and release signing key for in-place upgrades until an approved migration.
- Keep registration fail-closed until Main exposes the verified Google identity flow. Do not retain a misleading native password form that calls nonexistent production endpoints in a release build.

## 5. Blogger-first publishing behavior

The Flutter composer must:
- Require the user to authenticate through Main and select a Blogger blog owned by that same authenticated Google account.
- Create one canonical Blogger post for the text/caption and media.
- Upload photos through the member-authorized Main/Blogger path and verify the resulting Blogger media URLs.
- Use Blogger's native video editor/player flow for video where required; do not claim a direct binary upload route that Main does not implement.
- Reconcile the resulting Blogger post and media before showing full success.
- Show pending, partial, failed and retryable states truthfully. A text-only success must never be mislabeled as a fully published text+media post.
- Keep D1 social metadata and references only where Main owns those records; Blogger remains the canonical post/media store.

## 6. Four-repository verification

- Main: typecheck/build, Worker unit/integration tests, OAuth/session security tests, Blogger connected-blog ownership tests, combined text/photo/video publish/read-back tests and feed tests.
- Federation: protocol tests, signature/replay/idempotency tests and interoperability tests; no independent Flutter client access.
- Flutter: dependency-boundary check, `flutter analyze`, unit/widget tests, Android debug/release builds and real-device OAuth/deep-link/media tests against isolated staging.
- Actions Rank: pin reviewed immutable Main/Federation/Flutter commits and run contract tests against the same schema revision.
- Production: Main release workflow only; verify both domains, Worker health, OAuth, Blogger reconciliation, feed parity, native video playback, error rates and rollback path.

Never claim end-to-end success from a README, capability JSON, mocked widget test, local build or green CI alone.

## 7. Explicit non-goals

- No monorepo merge.
- No second backend, database, API gateway, object store or account system.
- No direct Flutter calls to Federation internals.
- No DNS changes or production secrets rotation from this repository.
- No production deployment from Flutter's Cloudflare Pages workflow.
- No Supabase or Xclone components.
