# Flutter client integration progress

Status: active implementation within the nine-repository Testagram architecture.

The Flutter client is the native Android presentation layer. It uses the Main Worker as the sole identity, API, Blogger integration, publishing, feed and media authority. The API repository owns the reviewed SDK and route contracts; Actions Rank, Federation and CDN are consumed only through their approved boundaries.

| Capability | Flutter responsibility | Authority | Current state |
|---|---|---|---|
| Account and sessions | Sign-in UI, secure refresh-token storage, short-lived access token handling and exact profile-handle resolution | Main Worker | OIDC/PKCE and session handling implemented; profile lookup uses privacy-filtered `/api/search`; live OAuth acceptance remains environment-dependent |
| Blogger onboarding | Start PKCE authorization, handle app callback, display inbox guidance | Main Worker and D1 | Implemented in Main, Flutter and the central API SDK; live Google OAuth acceptance remains environment-dependent |
| Blogger discovery | Display every writable blog and refresh after app resume | Main Worker | Implemented |
| Publishing | Compose and submit member-owned content | Main Worker and each member's Blogger account | Integrated |
| Feed and social graph | Render unified feed, follow, reactions and comments | Main Worker | Integrated |
| Notifications | Render inbox, mark notices read, execute Blogger setup actions | Main Worker | In-app inbox and Blogger onboarding actions implemented; native push/device acceptance remains environment-dependent |
| Messaging | List existing conversation summaries and message metadata; keep ciphertext hidden | Main Worker `/api/messages` | Read-only until verified device keys and E2EE are ready; new conversations, sends, reactions and deletion are disabled |
| Marketplace and creator M-Pesa payments | Order STK Push, callback reconciliation, payment status, creator support settlement and immutable journal posting | Main Worker/D1; currently registered-only in the API route inventory | Implemented in Main, but not yet promoted into the reviewed public OpenAPI/SDK contract. Flutter must not consume these routes as public APIs yet. Generic wallet balance, wallet-to-wallet transfers and legacy top-up/capability operations remain not migrated |
| Voice, video and Audio Spaces | Call history, signaling and TURN sessions | Legacy generic capability interface | Not migrated: Main has no call-signaling or TURN routes; calling UI remains unavailable |
| Public media | Upload and play member-owned Blogger media | Main Worker and Blogger | Integrated; provider/device acceptance remains |
| Federation | Render public federated references and interactions | Main Worker and Federation protocol library | Contract-bound |
| Ranking | Render ordered results returned by Main | Main Worker and Actions Rank | Contract-bound |
| TV health monitor | Manual GitHub Actions workflow probes the legacy TV catalogue | Legacy Go/PostgreSQL backend | Not migrated: `/internal/tv/catalog` and `/internal/tv/health` are absent from Main Worker; do not dispatch until the D1/Worker migration and verified catalogue transfer are complete |

## Verified migration distinctions

- Main contains marketplace M-Pesa STK initiation, authenticated callback reconciliation, order payment status and creator-support payment settlement with balanced journal entries. These are not equivalent to the legacy generic wallet API.
- Main does not expose the old `/api/capability`, `/api/wallet/*` or wallet-to-wallet transfer contracts. Do not infer generic wallet parity from marketplace checkout or creator-support payments.
- Keep generic wallet balance/transfers/top-ups disabled until their ownership, ledger, idempotency, reversal/refund and reconciliation contracts are explicitly migrated and tested in Main/D1.

## Release requirements

- Keep all account identity, authorization, Blogger tokens, publishing and synchronization on Main.
- Keep the Flutter and web product behavior aligned through the central API contracts.
- Register native OAuth callback routes in generated Android platform scaffolding and test the manifest generator.
- Verify real Google authorization, multi-blog discovery, post ingestion, notification actions and media playback on a physical Android device before claiming production acceptance.
- Keep the TV health monitor manual-only and unexecuted until its legacy PostgreSQL catalogue and OIDC-protected endpoints are migrated to Main/D1; the current `api.blueski.top` origin does not provide those routes.
- Keep private media disabled unless Main attests encrypted storage and recipient authorization.
