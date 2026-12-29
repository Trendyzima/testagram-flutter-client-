# Testagram hybrid social + knowledge screen system

Status: native Ask and Lists/Starter Packs implementation is in PR #313; the companion web navigation and Events workspace are in PR #930. These changes are under CI review and are not claimed as production-deployed.

## Product objective

Build one Testagram experience that combines four useful interaction models:
- Quora-like knowledge: questions, substantive answers, topics, answer revisions, accepted answers and contributor context.
- X-like conversation: concise posts, replies, quote posts, reposts, reactions, fast search and live conversation surfaces.
- Bluesky-like discovery: clear Following and Discover lanes, portable identity concepts and user-controlled discovery.
- Mastodon-like agency: chronological timelines, lists, content warnings, muted/blocked controls and transparent federation provenance.

These are interaction references only. Testagram owns its visual identity, code, data model, moderation policy, API and account system. Do not copy logos, names, exact layouts, proprietary assets or distinctive branded styling.

## Navigation information architecture

### Mobile primary navigation
The current Main-authenticated Flutter shell retains its seven existing primary destinations: Home, Explore, Search, Reels, Notifications, Messages and Profile. Ask and Lists & Starter Packs are available as dedicated secondary workspaces from the app-bar actions; this keeps the bottom navigation focused rather than adding a crowded eighth or ninth destination. Compose remains a contextual action and keeps its own tab and return destination.

Use clear selected states, labels and safe-area handling. Ask is connected to MainBloggerApi and the canonical Main Worker topic/question/answer/citation routes; it is not a local mock. Lists & Starter Packs uses the Main-owned curation, list and starter-pack routes. Validated Ask and list deep links open their owning workspace. Events deep links currently fall back to the Explore destination in the native shell; the dedicated Events workspace is implemented in the web application.

### Tablet and desktop
Use a three-column social layout at wide breakpoints:
- Left rail: Testagram mark, Home, Discover, Ask, Notifications, Messages (only when backed by a verified API), Bookmarks, Lists, Profile and Settings.
- Centre: active timeline, search results, question detail or profile.
- Right contextual rail: topic suggestions, relevant people, active conversation context and help. Every module must be driven by authorized Backend data; hide modules with no verified endpoint.
At medium widths collapse the left rail to icons and hide the right rail. At mobile use bottom navigation and full-width content.

## Screen specifications

### 1. Home / social timeline
- Header: Testagram identity, account/avatar action and refresh.
- Segmented timeline lanes: For you, Following, Latest, Media and Discover. These are distinct Backend feed modes: For you uses ranking when the Algorithm returns a complete valid ranking (otherwise the Backend falls back chronologically); Following scopes to accepted follows; Latest is chronological; Media requires ready media attachments; Discover excludes accounts the viewer already follows. Lists remain a future secondary surface and must not be represented as an available feed mode until its Backend contract exists.
- Composer: text, media, visibility and content-warning controls supported by verified Backend contracts. Show publishing progress and precise partial-success errors.
- Feed cards: author identity, timestamp, federation origin label when remote, body, media, reply/repost/quote/like/bookmark actions and accessible action counts.
- Pagination uses opaque cursors; refresh resets the cursor. Preserve scroll position when switching lanes where practical.
- Provide distinct loading, empty, offline, authorization, moderation and retry states. Never map API failure to an empty feed.

### 2. Discover
- Search entry with explicit People / Posts / Topics filters.
- Topic directory and topic detail entry points.
- Suggested accounts and public conversation discovery only when returned by Backend.
- Search results show why a result matched where the API provides that information.
- Do not expose remote protocol APIs or call Algorithm directly from Flutter.

### 3. Ask / knowledge hub
- Status: implemented in the native shell through MainBloggerApi and the shared KnowledgeHubApi interface; web Ask/Questions remains a first-class route.
- Tabs: For you, Following topics, Unanswered, Answered, Your questions.
- Question card: title, short body excerpt, topic chips, author, answer count, freshness and visibility marker where authorized.
- Question detail: full prompt, topics, author, status, accepted-answer marker, answer list, follow-question action and answer composer.
- Answer detail: author, body, revision history, helpful/endorsement controls only if backed by contract, accepted status and moderation state.
- Answer composer supports preview, draft preservation and clear edit/revision history.
- Question author may accept an answer subject to Backend policy; never let the client infer or locally grant acceptance.
- Questions are not posts and answers are not replies. They can be shared into the social graph only through explicit Backend-supported actions.
- Private/follower-only questions must not leak through search, previews, notifications or cached widgets.

### 4. Notifications
- Filters: All, Mentions, Replies, Answers, Follows, System.
- Unread indicator and mark-read action use Backend-confirmed state.
- Notification deep links must re-check authorization when opened.
- Moderation and security notices are clearly distinguished from social activity.

### 5. Profile
- Header: avatar, display name, handle, bio, verified status only if Backend supplies it, follow state and account privacy.
- Tabs: Posts, Replies, Answers, Media, Likes (only if visibility contract permits).
- Follower/following lists, block/mute controls and report action.
- Keep local and federated identity provenance explicit; do not imply a remote account is a native Testagram account.

### 6. Conversation / post detail
- Parent post, reply tree, quote/repost context and composer.
- Maintain context in long threads; visually distinguish reply depth without making content inaccessible.
- Moderation, deletion, visibility and block rules are enforced by Backend, not hidden client-side heuristics.

### 7. Lists and custom feeds
- Status: the native Lists & Starter Packs workspace is implemented in PR #313 and uses Main-owned `/api/curation`, `/api/lists` and `/api/starter-packs` routes.
- Members can create private/public lists, search and add members, remove members and delete owned lists. Public/private visibility and blocked-account checks remain server-enforced.
- Starter packs support member selection, up to three custom feeds, public/private visibility and idempotent follow reconciliation. Public packs can recommend public feeds; private packs can also include feeds owned by the creator. Following a pack never grants access to private profiles or feeds.
- Custom feeds remain a separate capability with their own rules and ranking controls; do not merge their data model into people lists.
- Chronological ordering must be available and clearly labeled.
- Feed settings and lane context explain whether results are ranked or chronological. The Main response's `ranking_mode` is authoritative: `algorithm` means the Algorithm supplied the ordering; `chronological` means Main returned chronological fallback/order. Do not infer successful ranking from the selected lane name.

### 8. Federation-aware content
- Show source network/provenance for remote items and a clear distinction between local and remote actions.
- Explain unsupported actions rather than silently dropping them.
- All signed-in interactions use the Testagram session and Backend facade. Flutter must not authenticate directly with ActivityPub or AT Protocol services.

### 9. Compose and publishing
- Unified compose entry offers Post, Ask a question and Answer (when opened from a question).
- Each composer has the correct data type and visibility options.
- Idempotency key, upload progress, cancellation, retry and partial-success behavior follow Backend contracts.
- Do not claim an attachment is published until Backend confirms attachment completion.

### 10. Settings, safety and account controls
- Privacy, muted words, blocks, content warnings, media preferences, accessibility, theme, language, federation controls and session management.
- Only expose a control when a corresponding Backend operation exists and its result can be verified.
- Destructive actions require confirmation and clear consequences.

## 11. Facebook-inspired Groups, Pages and Events

- Status: the web application has a dedicated cross-community Events workspace in PR #930. It selects communities, reuses the existing event calendar/API, and preserves membership visibility and RSVP rules. The native shell currently routes Events deep links to Communities rather than claiming a dedicated native Events screen.
- Group directory: public/private/hidden visibility, topic/category, member count, rules and join eligibility.
- Group detail: feed, pinned rules/content, member roster where allowed, roles, join requests/invites, post approval, reports and moderation decisions.
- Page experience: page identity and branding, owner/admin/editor roles, follower state, published content, events and action links.
- Event detail: host/co-host, schedule/time zone, location or online access, capacity/waitlist, RSVP, invitations, reminders, agenda, updates and cancellation state.
- Every membership, page role, RSVP and visibility decision is confirmed by Main. Never infer private membership or expose attendee lists to non-members.

## 12. Stories

- A Stories tray may show only authorized, unexpired stories.
- Viewer: sequential image/video/text stories, progress, pause/resume, mute, content warning, alt text/captions, report, block and hide controls.
- Composer: select media from the member's own Blogger publishing flow, set audience, preview, publish and show the canonical publishing result.
- Viewer lists, reactions and replies are privacy-controlled. Expiry is enforced server-side, not only by hiding a client card.
- Highlights/archive are opt-in and have explicit audience and deletion controls.
- The existing native Stories tray/viewer remains integrated with the current story service; do not add a second Stories model or duplicate route. Expiry, audience and viewer authorization remain server-enforced.

## 13. Live audio and video

- Live session lifecycle: scheduled, waiting, live, ended, cancelled and failed.
- Roles: host, co-host, speaker, moderator and listener/viewer, with explicit invite/request/approve/remove actions.
- Real-time surface: connection state, participant count, moderated chat/reactions, captions/transcripts, report/block controls and reconnection behavior.
- Recording requires explicit host and participant consent, visible recording state, retention policy and deletion controls.
- Live video uses the approved bounded ingest path, direct authorized playback and TTL reclamation. The temporary VPS is not a permanent media origin.
- The current Audio Spaces screen is a recovery/unavailable placeholder. Do not replace it with a fake room or payment-only screen. Enable live features only after Main signaling, room persistence, moderation, delivery and staging acceptance exist.

## 14. Marketplace and local commerce

- Discovery: search, categories, location filters only when the user supplies/permits location, price/sort, seller identity and listing status.
- Product detail: variants/stock, seller profile, questions/answers, reviews, saved products and report controls.
- Buyer journey: cart, checkout, order confirmation, delivery/status updates, cancellation and dispute/refund state.
- Seller journey: onboarding/verification, listing management, inventory, order handling, buyer communication and transparent insights.
- Payments and payouts must use the existing approved Main ledger/provider contract. The client never invents a paid/success state and must preserve idempotency/recovery.
- Product media remains tied to the seller's own verified Blogger blog.

## 15. User-directed feed explanations

- Show "Why am I seeing this?" only when Main supplies explicit reason codes or explanations for that item.
- Distinguish follows, prioritized creators, followed topics, reading/watch signals, media preferences, freshness and public conversation activity.
- Do not reveal sensitive inferred attributes or claim that a ranking reason is a fact about the member.
- Keep Following/Latest chronological behavior distinct from ranked For You.
- Provide dismiss/not-interested and recommendation reset controls where Main confirms the state.

## Visual language

- Preserve Testagram's own blue/aqua palette, typography, iconography and brand mark. Do not clone competitor color systems or logos.
- Use a calm, high-density reading surface: clear hierarchy, comfortable line length, thin separators, restrained cards and consistent spacing.
- Prioritize text readability and author attribution; avoid excessive gradients, shadows and decorative chrome.
- Respect light/dark mode, dynamic text scaling, screen readers, focus order, keyboard navigation and reduced motion.
- Use responsive max-width constraints for desktop reading surfaces; avoid stretching long-form answers across the full monitor width.
- Use consistent empty/loading/error components and accessible semantic labels for all actions.

## Implementation sequence and hard gates

1. Navigation and shared screen primitives; preserve existing routes and state behavior.
2. Home lane refinement using the already implemented home-feed API; lane names and query semantics are verified against `cmd/api/feed_home.go`.
3. Discover/search and profile surfaces using verified existing endpoints.
4. Notifications and conversation detail polish using existing Backend endpoints.
5. Ask hub and question/answer detail only after Backend question/answer handlers, authorization, visibility, moderation and OpenAPI contracts are implemented and tested.
6. Lists, custom feeds and federation controls only after their Backend contracts exist.
7. Cross-organ staging tests for privacy, blocks, mutes, remote provenance, media authorization and cursor pagination.
8. Flutter analyze, unit/widget tests, Android debug/release builds, web build and physical-device accessibility smoke tests.

## Acceptance checklist

- [ ] Mobile bottom navigation and desktop rail have identical destination semantics.
- [ ] Every destination has loading, empty, error, offline and unauthorized states where applicable.
- [ ] No screen fabricates records or success.
- [ ] Questions and answers remain distinct from posts and replies.
- [ ] Following and Latest are clearly differentiated from ranked For you.
- [ ] Every private item is authorized by Backend on fetch and deep-link open.
- [ ] Remote origin is visible and unsupported federation actions are explained.
- [ ] All signed-in requests use native Testagram authentication and public Backend APIs.
- [ ] Accessibility, responsive layout, dark mode and keyboard navigation pass tests.
- [ ] No third-party identity provider, hosted database, external account system, direct database, direct federation or direct Algorithm dependency is introduced; signed-in requests remain within Testagram-owned contracts.
