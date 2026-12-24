# Testagram ten-node integration (nine core + one supporting node)

This repository owns the native Flutter Android experience. The production website and sole API/runtime remain owned by `Trendyzima/blogger-and-GitHub-`.

## Production origins and ownership

- Website: `https://blueski.top` and `https://www.blueski.top`, built from the Main repository and deployed through its approved production workflow.
- API: `https://api.blueski.top`, the sole Main Cloudflare Worker API.
- Flutter native app: this repository; it is a client, not the production website host or a second backend.
- Cloudflare is the durable platform/backend layer. Blogger remains each member's own publishing and durable public-media origin.

## Ten-node integration scope

The product core consists of nine repositories: Main, Flutter, API, Actions Rank, Federation, CDN compatibility, The Algorithm, Community Notes and the bounded video-staging worker (`Trendyzima/Testagram-backend-`). The tenth node is `Trendyzima/Testagram-data-centre-`, a supporting integration repository for data lifecycle, migration, retention, deletion, recovery, privacy and resource-boundary conformance.

Data Centre participates in the ten-node CI/acknowledgment mesh. It is not a tenth product runtime, public API, identity authority, independent database, durable media origin or Flutter backend. The nine-core source lock may exclude it from product runtime dependencies while the ten-node registry includes it for integration verification; those scopes are intentionally distinct.

## Nine core repositories

1. Main — `Trendyzima/blogger-and-GitHub-`: sole production webapp, Cloudflare Worker/D1 API and account/product authority.
2. Flutter — `Trendyzima/testagram-flutter-client-`: native Android experience, device permissions, secure client session storage and native media playback.
3. API — `Trendyzima/testagram-api`: versioned OpenAPI contracts, DTOs and SDKs.
4. Actions Rank — `Trendyzima/actions-rank`: CI integration contracts and offline ranking/quality evaluation.
5. Federation — `Trendyzima/federation`: ActivityPub protocol and conformance components integrated through Main.
6. CDN — `Trendyzima/cdn-`: media delivery compatibility, range/cache and authorization fixtures; not a replacement media origin.
7. The Algorithm — `Trendyzima/the-algorithm`: ranking logic and evaluation inputs; not a separately hosted production service.
8. Community Notes — `Trendyzima/communitynotes`: contextual notes/rating concepts and schemas; Main authorizes and serves product data.
9. Temporary video ingestion — `Trendyzima/Testagram-backend-`: bounded Blogger video-feed metadata discovery/staging only; not a competing app backend.

## Supporting tenth repository

`Trendyzima/Testagram-data-centre-` supplies data-lifecycle and migration conformance fixtures and historical infrastructure source inventory. It has no production runtime authority. Its integration role is verified through Actions Rank's ten-node mesh and its own repository-local metadata-only acknowledgment.

## Dynamic native-client contract

All product screens must be backed by the Main API through the shared API contracts/client. Do not ship static mock data as if it were live Testagram content.

- Feed, posts, replies, likes, reposts, bookmarks and saved content load from Main APIs with cursor pagination and server-authorized mutations.
- Profiles, follow state, connections and suggestions load from Main APIs and reflect server state after mutations.
- Explore, search, hashtags and trends load current discovery/search responses.
- Notifications load from the Main notification API and use its event stream where supported, with bounded reconnect/backoff.
- Messaging and calls use the approved Main communication APIs; private content remains behind authenticated requests.
- Reels and video screens discover metadata through Main and play the original member-owned Blogger media/player. The temporary worker never becomes a binary media host.
- Knowledge, communities, federation, marketplace, wallet and creator screens must show live API-backed state only where the corresponding contract is implemented. Unsupported operations must be explicitly unavailable, not simulated as successful.
- Settings and account state must be read from and written to Main; preserve the existing authentication/session flow.

Every data-backed screen needs loading, empty, error and retry states; stale-request protection; bounded pagination where applicable; and a refresh path. Mutations must reconcile from server responses. Device-only state (for example theme preference or local drafts) must be clearly distinguished from server-owned state.

## Client security and ownership invariants

- Main remains the sole account, authorization, D1 and product-state authority.
- Flutter consumes the reviewed API surface from `Trendyzima/testagram-api`; it does not create a parallel backend or write directly to D1.
- Never store Google provider credentials in the app. Keep access/session tokens in the existing secure client session boundary.
- Never change working authentication/OIDC/session flows as a side effect of dynamic-screen work.
- Preserve member-owned Blogger blog IDs and post IDs. Route Blogger publishing through Main; never publish through a central Testagram Blogger account.
- Do not use a VPS, retired backend, data-centre runtime, YouTube/Vimeo fallback or alternate public media bucket as a substitute for the approved data path.
- Keep all production API defaults on `https://api.blueski.top` and site links on `https://blueski.top`.

## Current Main API compatibility audit — hard release gate

The approved Main Worker does **not** expose a generic `POST /api/capability` dispatcher. The API route inventory treats that dispatcher as registered-only, and Main's current Worker route table does not implement it. Flutter must not send capability calls to a retired Go backend, the Instabox VPS, or any alternate service.

The following existing client wrappers therefore must not be represented as production-integrated merely because a screen exists:

- Wallet balances, transactions, M-Pesa deposits/withdrawals, tips and transfers.
- Calls and audio-space signaling.
- Capability-based conversation discovery, message mutations, and encrypted-send operations.
- Any commerce/monetization action that still routes through the generic capability dispatcher.

Main's current direct-message read route can return legacy server-decrypted message bodies, while new message POSTs fail closed with `E2EE_NOT_READY` until the reviewed end-to-end encryption/device lifecycle is implemented. Flutter must continue to suppress legacy plaintext bodies and keep plaintext composition disabled. Do not replace this boundary with a plaintext fallback or a generic RPC route.

Before any of these capabilities is marked complete, implement a dedicated Main Worker endpoint and D1/authorization model, publish its request/response schema in `testagram-api`, add Main-side abuse/privacy tests, then migrate Flutter to that typed endpoint. Financial and payment flows additionally require idempotent ledger semantics, reconciliation and real provider acceptance; calls/audio spaces require reviewed signaling and authorization. Until then, their UI must show an explicit unavailable state rather than simulated success.

## Evidence required before calling a screen complete

- Flutter analyze and unit/widget tests pass on the exact commit.
- API contract tests prove request/response compatibility with the pinned API SDK.
- Screen tests cover loading, empty, failure/retry, pagination, refresh and successful mutation reconciliation.
- Authenticated integration tests cover session restoration and authorization boundaries without exposing provider secrets.
- Android staging tests verify real API behavior and Blogger video playback; a WebView shell or static screenshot is not native feature acceptance.
- Production domain smoke tests confirm the website still comes from GitHub Pages and native deep links resolve to the correct app route.

A successful Flutter build alone does not prove live API functionality or production acceptance.
