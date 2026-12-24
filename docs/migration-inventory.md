# Flutter client integration inventory

This document records the current native client capabilities and their owning contracts in the ten-node Testagram fusion mesh (nine core repositories plus the supporting Data Centre node).

| Area | Flutter implementation | Main-owned contract |
|---|---|---|
| Authentication | Native sign-in, session restoration, secure refresh-token storage | Google OIDC, PKCE, mobile sessions, rotation and revocation |
| Blogger connection | Native PKCE start and callback handling | User-bound Blogger OAuth transaction and encrypted provider credentials |
| Blogger onboarding | Inbox actions for connection and empty-blog setup | Blogger onboarding and setup-required notifications |
| Blogger discovery | Account blog list, all writable blogs, refresh on resume | Paginated blog discovery and role persistence |
| Feed | For You, Following and topic feeds | Main privacy-filtered feed APIs |
| Publishing | Composer and media selection | Member-owned Blogger publishing and reconciliation |
| Notifications | Inbox, read state and actionable onboarding notices | Main notifications API |
| Video | Native playback for verified direct Blogger files; Blogger player for opaque video tokens | Main public video feed and playback classification |
| Federation | Public remote content and interactions | Main authorization and Federation protocol library |
| Ranking | Render server-provided ordering | Actions Rank contract invoked by Main |

## Integration rules

1. Flutter calls Main for all product operations; it does not call Blogger or private services directly.
2. Main remains the sole authority for identity, authorization, canonical post state, media ownership and synchronization.
3. Each member publishes through their own connected Blogger account and blogs.
4. The API repository owns the typed SDK and OpenAPI contract used to validate Flutter/Main compatibility.
5. Native callback URLs must be registered by the generated Android platform workflow and covered by automated tests.
6. Production acceptance requires real Google OAuth, multi-blog discovery, post synchronization and device-level callback verification.
