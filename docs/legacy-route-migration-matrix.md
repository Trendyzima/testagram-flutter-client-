# legacy client → standalone Flutter route migration matrix

Source: `Trendyzima/legacy client-9b4dz1-9b4dz1-8936-20260809tr/mobile` at the inspected `main` snapshot.
Destination: `Trendyzima/testagram-flutter-client-`.

## Audit baseline

- The source mobile client contains **121 Dart files** under `mobile/lib/`.
- Its GoRouter configuration declares **214 route entries** (214 unique path patterns).
- The destination is deliberately a clean Flutter application, not a copy of the legacy client monorepo.
- The destination currently has native authentication plus Home/Feed, Explore, Notifications, Threads and Polls surfaces. The source's remaining route families are not yet feature-parity migrated.
- A route is not counted as migrated merely because a generic page, navigation link or migration notice exists.

## Route status

| Status | Meaning |
|---|---|
| **Ported slice** | A destination screen uses Testagram-native authentication and the Testagram Backend API, with relevant tests. This does not imply every sub-route in that domain is complete. |
| **Not ported** | The route exists in the source but does not yet have a verified equivalent in the destination. |
| **Blocked on Backend contract** | The source behavior relies on a direct database/RPC/Edge Function operation for which no matching public Backend route has been verified. |

## Source route inventory

- `/setup` — Not ported
- `/auth` — Ported slice
- `/` — Ported slice
- `/explore` — Ported slice
- `/search` — Not ported
- `/discover` — Not ported
- `/discover/suggested` — Not ported
- `/discover/popular` — Not ported
- `/discover/fediverse` — Not ported
- `/threads` — Ported slice
- `/post/:postId/replies` — Ported slice
- `/post/:postId/likes` — Ported slice
- `/post/:postId/reposts` — Ported slice
- `/post/:postId/quotes` — Ported slice
- `/post/:postId/quote-likes` — Not ported
- `/post/:postId` — Ported slice
- `/communities` — Not ported
- `/c/:name` — Not ported
- `/c/:name/posts` — Not ported
- `/c/:name/members` — Not ported
- `/c/:name/chat` — Not ported
- `/c/:name/events` — Not ported
- `/c/:name/shop` — Not ported
- `/thread/:id` — Not ported
- `/thread/:threadId/replies` — Not ported
- `/tv` — Not ported
- `/channel/:handle` — Not ported
- `/iptv` — Not ported
- `/tv/channels` — Not ported
- `/tv/reels` — Not ported
- `/stream/:streamId` — Not ported
- `/tv/live/:streamId` — Not ported
- `/videos` — Not ported
- `/shorts` — Ported slice: authenticated video-only feed, vertical swipe playback, active/next player lifecycle, view recording and social interactions; separate Data Centre HLS catalog/channel integration remains open
- `/videos/watchlater` — Not ported
- `/hashtags` — Ported slice: native trending hashtag directory backed by the Backend's seven-day public-topic endpoint, including viewer follow-state indicators
- `/hashtag/:tag` — Ported slice: privacy-filtered, cursor-paginated hashtag timeline, post-detail navigation, authenticated follow/unfollow controls and multi-media cards
- `/leaderboard` — Not ported
- `/leaderboard/creators` — Not ported
- `/products` — Not ported
- `/marketplace` — Not ported
- `/p/:productId` — Not ported
- `/shop` — Not ported
- `/mall` — Not ported
- `/orders` — Not ported
- `/create-ad` — Not ported
- `/my-ads` — Not ported
- `/ad-analytics` — Not ported
- `/admin/ad-config` — Not ported
- `/admin/ads` — Not ported
- `/admin/ads-management` — Not ported
- `/news` — Not ported
- `/news/:id` — Not ported
- `/history` — Not ported
- `/fediverse` — Not ported
- `/fediverse/feed` — Not ported
- `/fediverse/discover` — Not ported
- `/fediverse/organic-discovery` — Not ported
- `/fediverse/instances` — Not ported
- `/fediverse/mastodon` — Not ported
- `/fediverse/inbox` — Not ported
- `/fediverse/relay` — Not ported
- `/fediverse/analytics` — Not ported
- `/fediverse/identity` — Not ported
- `/fediverse/controls` — Not ported
- `/fediverse/profile` — Not ported
- `/fediverse/profile/posts` — Not ported
- `/fediverse/profile/threads` — Not ported
- `/fediverse/profile/replies` — Not ported
- `/fediverse/profile/media` — Not ported
- `/fediverse/profile/videos` — Not ported
- `/fediverse/profile/podcasts` — Not ported
- `/fediverse/profile/series` — Not ported
- `/fediverse/profile/likes` — Not ported
- `/fediverse/profile/featured` — Not ported
- `/fediverse/profile/tips` — Not ported
- `/fediverse/profile/gifts` — Not ported
- `/fediverse/profile/followers` — Not ported
- `/fediverse/profile/following` — Not ported
- `/fediverse/profile/analytics` — Not ported
- `/spaces` — Not ported
- `/spaces/:id` — Not ported
- `/space-recording/:id` — Not ported
- `/space/:id` — Not ported
- `/space/:id/recordings` — Not ported
- `/start-stream` — Not ported
- `/tv-studio` — Not ported
- `/tv-studio/:streamId` — Not ported
- `/tv-studio/:streamId/guests` — Not ported
- `/creator-studio` — Not ported
- `/creator-studio/:section` — Not ported
- `/notifications` — Ported slice
- `/messages` — Not ported
- `/profile` — Not ported
- `/bookmarks` — Not ported
- `/profile/:username/followers` — Not ported
- `/profile/:username/following` — Not ported
- `/profile/:username/posts` — Not ported
- `/profile/:username/threads` — Not ported
- `/profile/:username/replies` — Not ported
- `/profile/:username/media` — Not ported
- `/profile/:username/videos` — Not ported
- `/profile/:username/likes` — Not ported
- `/profile/:username/podcasts` — Not ported
- `/profile/:username/series` — Not ported
- `/profile/:username/tips` — Not ported
- `/profile/:username/gifts` — Not ported
- `/profile/:username/analytics` — Not ported
- `/profile/:username` — Ported slice (native profile header and follow state; username deep links and profile sections remain open)
- `/settings` — Not ported
- `/settings/account` — Not ported
- `/settings/appearance` — Not ported
- `/settings/connections` — Not ported
- `/settings/notifications` — Not ported
- `/settings/privacy` — Not ported
- `/notification-preferences` — Not ported
- `/ad-performance` — Not ported
- `/admin` — Not ported
- `/admin/ads-review` — Not ported
- `/admin/fraud` — Not ported
- `/admin/governance` — Not ported
- `/admin/identity-verification` — Not ported
- `/admin/overview` — Not ported
- `/admin/platform-revenue` — Not ported
- `/admin/revenue` — Not ported
- `/admin/seo` — Not ported
- `/admin/staff-recruitment` — Not ported
- `/admin/users` — Not ported
- `/admin/verifications` — Not ported
- `/ai` — Not ported
- `/ai-bot-setup` — Not ported
- `/analytics` — Not ported
- `/appeals` — Not ported
- `/blocked` — Not ported
- `/boost-analytics/:postId` — Not ported
- `/boost-create` — Not ported
- `/call/:callId` — Not ported
- `/challenge/:id` — Not ported
- `/credits` — Not ported
- `/daily-rewards` — Not ported
- `/fraud-detection` — Not ported
- `/help` — Not ported
- `/interests` — Not ported
- `/jobs` — Not ported
- `/leaderboard/challenges` — Not ported
- `/lists` — Not ported
- `/lists/:id` — Not ported
- `/monetization` — Not ported
- `/payouts` — Not ported
- `/platform-inbox` — Not ported
- `/podcasts/analytics` — Not ported
- `/podcasts/search` — Not ported
- `/policy` — Not ported
- `/polls` — Ported slice
- `/post-analytics` — Not ported
- `/post-analytics/:postId` — Not ported
- `/post-remote` — Not ported
- `/post-remote/likes` — Not ported
- `/post-remote/quotes` — Not ported
- `/post-remote/replies` — Not ported
- `/post-remote/reply/:replyId` — Not ported
- `/post-remote/reposts` — Not ported
- `/post/:postId/quote` — Not ported
- `/post/:postId/reply/:replyId` — Not ported
- `/premium` — Not ported
- `/privacy` — Not ported
- `/profile-features` — Not ported
- `/referral` — Not ported
- `/referrals` — Not ported
- `/regulator` — Not ported
- `/regulator/analytics` — Not ported
- `/regulator/announce` — Not ported
- `/regulator/audit` — Not ported
- `/regulator/employees` — Not ported
- `/regulator/features` — Not ported
- `/regulator/moderation` — Not ported
- `/regulator/platform` — Not ported
- `/regulator/reports` — Not ported
- `/regulator/wallets` — Not ported
- `/revenue-analytics` — Not ported
- `/rewards` — Not ported
- `/ride` — Not ported
- `/scheduled` — Not ported
- `/seller/:username` — Not ported
- `/series` — Not ported
- `/sessions` — Not ported
- `/sports` — Not ported
- `/staff` — Not ported
- `/story-analytics` — Not ported
- `/team-chat` — Not ported
- `/terms` — Not ported
- `/thread/:threadId/likes` — Not ported
- `/thread/:threadId/quote-likes/:quoteId` — Not ported
- `/thread/:threadId/quotes` — Not ported
- `/thread/:threadId/reply-likes/:replyId` — Not ported
- `/thread/:threadId/reposts` — Not ported
- `/threads/create` — Not ported
- `/trending/:topic` — Not ported
- `/verify` — Not ported
- `/verify-identity` — Not ported
- `/wallet` — Not ported
- `/wallet/analytics` — Not ported
- `/wallet/converter` — Not ported
- `/wallet/history` — Not ported
- `/wallet/mpesa` — Not ported
- `/wallet/pocket` — Not ported
- `/wallet/receive` — Not ported
- `/wallet/referrals` — Not ported
- `/wallet/reminders` — Not ported
- `/wallet/savings` — Not ported
- `/wallet/scheduled` — Not ported
- `/wallet/security` — Not ported
- `/wallet/send` — Not ported
- `/wishlist` — Not ported

## Domain-level parity

| Domain | Source modules | Destination status |
|---|---|---|
| Authentication, recovery, legal acceptance, session lifecycle | `features/auth`, `core/auth` | Ported slice: Testagram-native PostgreSQL-backed identity, password login, rotating refresh sessions, recovery and revocation; no external identity-provider SDK or third-party session implementation. |
| Home feed, post details, replies, reactions, reposts, bookmarks, quotes | `features/feed`, `features/posts` | Ported slice: read feed, native text post publishing with visibility and idempotency, native post detail, replies, reactions, reposts, bookmarks, and likes/reposts/quotes lists; main-feed media attachment, drafts, scheduling and quote creation remain open |
| Threads | `features/threads` | Ported slice: timeline, composer, interactions and image attachment |
| Explore, search, follow graph, trends, hashtags, sports | `features/explore`, `features/discovery` | Ported slices: people/post search, follow basics, trending hashtag directory/chips and privacy-filtered hashtag timelines; personalized topic ranking, broad discovery feeds and sports routes remain open |
| Notifications | `features/notifications` | Ported slice: list and mark read; preferences, realtime and push remain open |
| Profiles, followers, profile sections, privacy, lists, blocks, mutes | `features/profile`, `features/social`, `features/settings` | Ported slices: authenticated privacy-aware profile header, follow state/action, paginated followers and following lists, privacy-filtered profile posts with post-detail navigation; profile editing and settings remain open |
| Direct messages, platform inbox, team chat, calls | `features/messages` | Blocked on verified messaging/E2EE/call contracts |
| TV, IPTV, video, shorts, studio, live spaces | `features/tv`, `features/videos`, `features/spaces` | Shorts ported slice: public MP4/WebM post attachments play in a native vertical feed; dedicated Data Centre HLS channels/catalog, live studio and spaces remain not ported and require Backend-owned contracts |
| Communities, challenges, polls, events | `features/communities`, `features/challenges`, `features/social` | Not ported |
| Marketplace, storefronts, orders, wishlist, wallet, M-Pesa, credits, premium | `features/marketplace`, `features/wallet`, `features/commerce` | Blocked on verified commerce/payment contracts |
| Creator, podcasts, series, analytics, referrals, rewards, advertising | `features/creator`, `features/ads` | Not ported |
| Moderation, appeals, verification, admin, regulator, SEO tools | `features/moderation`, `features/admin` | Not ported; requires role-scoped Backend contracts |
| Fediverse | `features/fediverse` | Not ported; Federation service remains behind Backend-owned client contracts |
| News | `features/news` | Not ported |
| Accessibility, offline, deep links, localization, release identity | `core`, platform and test modules | Partial; verify each separately |

## Migration rules

1. Port behavior and presentation; **never port client-owned database data-access code**.
2. Every data operation must use a typed destination API method backed by a verified public Testagram Backend route.
3. Authentication is Testagram-native through the Backend `/api/auth/*` routes. Flutter must not use an external identity-provider SDK or provider-owned database/storage APIs for product data.
4. Do not introduce unapproved data stores, cache clients, direct database access, service-role credentials, private service URLs, or copied server-side clients.
5. Do not invent API routes, return fake success, or replace failed requests with empty data. Show a clear unsupported/error state until the owning Backend contract exists.
6. Port pure presentation widgets and deterministic policy code only after checking their transitive imports. Rewrite tests around Main API fixtures and canonical response semantics.
7. Each migrated route must have loading, empty, retry, timeout, offline, authorization and permission states as applicable, plus tests and Android/web builds.

## Cutover

legacy client remains the source of truth and fallback during migration. Do not delete, archive, redirect, or overwrite it. Retire it only after all routes are migrated or explicitly approved for retirement and production data/session/deep-link/signing cutover is verified.
