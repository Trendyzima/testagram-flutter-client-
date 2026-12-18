# Web and Android screen parity baseline

**Canonical web:** `Trendyzima/blogger-and-GitHub-`  
**Android client:** `Trendyzima/testagram-flutter-client-`  
**Canonical API/runtime:** Main Cloudflare Worker and D1 in the web repository.  
**Contract registry:** `Trendyzima/testagram-api`.

## Product requirement

Android is a native presentation of the same Testagram product, not a reduced Blogger reader and not a second product backend. The web and Android surfaces must share route identity, data definitions, permissions, state transitions, empty/error/loading behavior, post and media ownership, and deep-link semantics. Native interaction may differ where platform conventions require it, but the product capability and information shown must match.

## Runtime boundary

- All authenticated product requests and all canonical feed, Blogger account, publishing and media operations go to Main's Cloudflare Worker.
- Main owns identity, authorization, D1 social records, Blogger connections, publishing, canonical post identity and media verification.
- Every creator publishes to their own connected Blogger blog. Never route user content through a central Testagram Blogger account.
- Flutter must not use the legacy `BackendApi` as a fallback for Main-authenticated sessions. It must not call Blogger REST, D1, CDN services or another API runtime directly.
- API schemas and generated/typed client contracts belong in `testagram-api`; the six repositories are coordinated through immutable source pins and CI, not six runtime servers.

## Web route inventory and Android migration state

The canonical web navigation currently registers these product routes. Status below describes the production Main Worker-backed Flutter shell, not whether an unused legacy widget happens to exist in the repository.

| Web route | Android screen target | Current Main-backed state |
|---|---|---|
| home | Home / For You / Following / Latest | Partial: Blogger public feed only; not full social feed parity |
| videos | Videos | Partial: Blogger video screen exists |
| video-history | Watch history | Not in Main-backed shell |
| posts | Posts archive | Not in Main-backed shell |
| post | Post detail / thread | Not in Main-backed shell |
| hashtags | Hashtag discovery | Not in Main-backed shell |
| search | Unified search | Not in Main-backed shell |
| explore | Explore | Not in Main-backed shell |
| notifications | Notifications | Not in Main-backed shell |
| messages | Direct messages | Not in Main-backed shell |
| profile | Own and member profiles | Partial: connected Blogger account view only |
| saved | Saved posts | Not in Main-backed shell |
| people | People directory | Not in Main-backed shell |
| trending | Trending | Not in Main-backed shell |
| media | Photos and media | Not in Main-backed shell |
| settings | Settings and Blogger connections | Partial: account/publishing settings only |
| about | About Testagram | Not in Main-backed shell |
| pages | Community Pages | Not in Main-backed shell |
| communities | Communities | Not in Main-backed shell |
| questions | Questions and answers | Not in Main-backed shell |
| moderation | Moderation | Not in Main-backed shell |
| marketplace | Marketplace | Not in Main-backed shell |
| monetization | Creator Studio | Not in Main-backed shell |
| feeds | Custom feeds | Not in Main-backed shell |
| curation | Lists and starter packs | Not in Main-backed shell |
| federation | Fediverse | Not in Main-backed shell |
| mentions | Mentions | Not in Main-backed shell |
| desk | Social Desk | Not in Main-backed shell |

The legacy `MainShell` contains additional widgets but is wired to `BackendApi`, not the approved Main Worker contract. It must not be presented as production parity or silently selected as a fallback. Each feature must be migrated to explicit Main-owned routes and typed DTOs before its navigation destination is enabled in the Main-backed app.

## Shared visual tokens

Android `TestagramTheme` mirrors the authoritative web tokens in `src/theme.css`:

| Token | Web | Flutter |
|---|---|---|
| Light background | `#F4F6FB` | `#F4F6FB` |
| Light surface | `#FFFFFF` | `#FFFFFF` |
| Raised surface | `#F7F9FD` | `#F7F9FD` |
| Primary | `#4968ED` | `#4968ED` |
| Strong primary | `#3554D8` | `#3554D8` (interaction state target) |
| Main text | `#18243A` | `#18243A` |
| Muted text | `#71809A` | `#71809A` |
| Dark background | `#0C1321` | `#0C1321` |
| Dark surface | `#141E30` | `#141E30` |
| Dark raised | `#1A2940` | `#1A2940` |
| Dark border | `#2A3952` | `#2A3952` |
| Card radius | 22px | 22dp |
| Control radius | 12px | 12dp |

The Flutter theme test locks the core color, surface and radius values so later native changes cannot drift from the web design system.

## Definition of done for each screen

A screen is not parity-complete because it merely exists or has a navigation label. It must:

1. Use the same route/deep-link identity and access rules as web.
2. Consume the same versioned API schema and typed response model.
3. Render the same server-backed content, creator identity, counts, media references and privacy state.
4. Implement the same user actions with server-authoritative success/failure and idempotency where needed.
5. Match loading, pagination, refresh, empty, offline, error and permission-denied states.
6. Preserve accessibility labels, responsive layout, light/dark tokens and Testagram component language.
7. Pass Flutter unit/widget tests, API contract tests and a real Android staging workflow for high-risk paths.

## Required delivery order

1. Unify the Main Worker API adapter and typed DTOs; remove the legacy backend fallback from production auth routing.
2. Complete Home/feed, post detail, composer and profile because they form the core social loop.
3. Complete Explore/search/trending/hashtags and video/history/media.
4. Complete notifications, mentions, saved posts, messages and relationships.
5. Complete communities, questions, pages, custom feeds, lists and federation.
6. Complete marketplace, creator studio, moderation and settings.
7. Verify web/Android parity against the same seeded and live Main Worker accounts, including Blogger-owned publishing and media reconciliation.

Do not enable a route in production navigation until its API contract and user journey are implemented. Do not claim full web/Android parity while any row remains partial or not migrated.
