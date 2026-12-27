# Testagram Android ↔ Website Screen Parity Contract

## Authority and non-negotiable boundaries

- The production website and product/runtime source of truth is `Trendyzima/blogger-and-GitHub-`.
- This repository, `Trendyzima/testagram-flutter-client-`, owns Android presentation, navigation, device integration and native media playback.
- Main owns identity, authorization, Blogger publishing, canonical posts/media references, feeds, social records, notifications and production runtime.
- Use Main's documented/implemented API contracts. Do not revive legacy BackendApi routes as a substitute for Main integration.
- Preserve Testagram branding, theme tokens, typography, spacing, component language and website information architecture. Do not redesign the product or substitute another brand.
- Blogger remains per-member canonical publishing/media ownership. Do not create a central publishing blog or duplicate media store.
- Do not add Supabase or Xclone.

## Evidence-based baseline (2026-12-19)

Website route registry in `src/app-navigation.ts` declares 28 page types:
`home, mentions, post, videos, video-history, posts, hashtags, search, explore, notifications, messages, profile, saved, people, trending, media, settings, about, pages, communities, questions, moderation, marketplace, monetization, feeds, curation, federation, desk`.

Website primary navigation declares 9 destinations:
Home, Search, Feeds, Reels, Posts, Tags, Market, Pages, Groups.

Website mobile navigation declares 6 destinations:
Home, Explore, Search, Reels, Alerts, Profile.

The current Main-backed Flutter `MainBloggerShell` exposes 6 tabs:
Home, Explore, Search, Videos, Alerts, Profile, plus a post composer.

The Flutter README explicitly states that the current Main-backed mobile shell deliberately limits its supported product surface to feed, account and Blogger publishing, and that messaging/calls, wallet, discovery, federation settings and other modules are not complete until migrated to reviewed Main API contracts and accepted end to end.

The Flutter repository contains an older `MainShell` and legacy feature folders, but those are not evidence of parity on the current Main-backed authentication path. Do not wire them in until their API ownership, auth, data contracts and backend behavior are reconciled with Main.

## Required parity matrix

| Website route | Android screen / behavior | Parity status at audit |
|---|---|---|
| home | Home timeline with For You / Following / Latest and website-equivalent post cards/actions | Partial |
| mentions | Mentions inbox and individual target navigation | Gap |
| post | Canonical post detail, replies, quote/repost/reaction/bookmark | Gap / verify route |
| videos | Full-screen Blogger Reels feed and native playback | Partial; existing implementation |
| video-history | Watched video history | Gap |
| posts | All posts timeline and filters | Gap |
| hashtags | Hashtag directory and detail timelines | Gap |
| search | Unified search across website-supported content types | Partial |
| explore | Topics, people and discovery modules | Partial |
| notifications | Individual notification IDs, read state, filters and deep links | Partial |
| messages | Inbox, conversation detail, attachments and message state | Gap |
| profile | Profile header, tabs, media, follows and privacy behavior | Partial |
| saved | Saved posts and collections where supported | Gap |
| people | People discovery and relationship actions | Partial |
| trending | Trends with time/topic context and drill-down | Gap |
| media | Photos/media library and ownership-aware browsing | Gap |
| settings | Account, privacy, security, sessions and preferences | Partial |
| about | About/help/legal content matching website | Gap |
| pages | Community pages and page membership/content | Gap |
| communities | Community directory and community detail | Gap |
| questions | Questions, answers, topics and knowledge surfaces | Gap |
| moderation | Role-gated moderation queues, actions and appeals | Gap |
| marketplace | Product discovery, seller and order surfaces | Gap |
| monetization | Creator Studio, analytics and eligible monetization surfaces | Gap |
| feeds | Custom feed directory, follow/pin/manage and feed timelines | Gap |
| curation | Lists and starter packs | Gap |
| federation | Federation settings and identity boundaries | Gap |
| desk | Social Desk / multi-column desktop-equivalent workspace adapted to mobile | Gap |

Status is an engineering baseline, not a claim that every website route currently has a complete or live backend implementation. Route-by-route verification against Main is required before marking any gap complete.

## Implementation requirements

1. Build a single typed Android route registry mapped to the website's canonical route names and deep links. Every route must have an explicit screen, authorization requirement, API contract, loading/empty/error/retry state and test.
2. Reproduce the website's visual system from Main's actual theme tokens and components. Centralize tokens and shared primitives; avoid screen-specific guessed colors, paddings or typography.
3. Match responsive information architecture: website-equivalent mobile bottom navigation, secondary navigation, page titles, tabs, action placement, cards, dialogs, sheets and content hierarchy. Preserve desktop-specific concepts through mobile-appropriate layouts without removing features.
4. Migrate screens in vertical slices using Main's existing APIs and the shared API contract/SDK. Add backend support in Main and API contract updates where a capability is genuinely missing; do not fake data or build disconnected local-only interactions.
5. Keep per-user Blogger ownership, post history, canonical media URLs, idempotency and synchronization behavior intact. Reels must continue using verified Blogger direct media or Blogger's own opaque player URL; never scrape media URLs or introduce a competing binary store.
6. Keep notifications, account state, unread counts, deep links and navigation consistent across web and Android.
7. Add screenshot/golden tests for visual parity at representative Android sizes, widget tests for navigation and screen states, integration tests for critical user journeys, and physical-device acceptance for OAuth, Blogger publishing, notifications and video playback.
8. Build and publish QA APKs from the verified staging configuration. Production signing/release remains gated by real-account and physical-device acceptance. A successful compile alone is not parity.

## Delivery order

- Slice 1: shared theme/components, route registry, app shell, Home timelines, post cards/details, composer and profile.
- Slice 2: Search, Explore, People, Hashtags, Trending, Feeds and Curation.
- Slice 3: Reels, media library and video history, preserving Blogger-native ownership/playback.
- Slice 4: Notifications, Mentions, Messages and account/settings.
- Slice 5: Pages, Communities, Questions/Knowledge and Federation.
- Slice 6: Marketplace, Creator Studio/Monetization, Moderation and Social Desk.

Each slice must be built, integrated with Main, run, fixed and verified before it is described as complete. Do not mark the entire app as a website replica until all 28 registered page types and the website's supported interactions have passed the acceptance criteria.


## Federation parity

The Flutter client consumes the same Main-owned ActivityPub discovery and account settings APIs as the web application. The Home timeline interleaves Blogger and federated public posts chronologically; Explore surfaces a remote conversation rail; Search can show the federated result group when Main returns it. Remote actors open as remote profiles with their canonical actor URL, instance handle and explicit Follow action. The local account profile exposes the member's own federation identity state and links to the full federation control panel.

Remote attachment URLs are validated as HTTPS and rendered directly from the originating server. The client must not upload, mirror, proxy or persist remote media bytes in Blogger, app storage, CDN or VPS. If a remote instance is unavailable, locally loaded Blogger content remains usable. ActivityPub follow acceptance and remote profile details are controlled by Main and the remote server; the client must not simulate success.
