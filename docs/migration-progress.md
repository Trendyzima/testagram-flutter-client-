# Flutter client integration progress

Status: active implementation within the six-repository Testagram architecture.

The Flutter client is the native Android presentation layer. It uses the Main Worker as the sole identity, API, Blogger integration, publishing, feed and media authority. The API repository owns the reviewed SDK and route contracts; Actions Rank, Federation and CDN are consumed only through their approved boundaries.

| Capability | Flutter responsibility | Authority | Current state |
|---|---|---|---|
| Account and sessions | Sign-in UI, secure refresh-token storage, short-lived access token handling | Main Worker | Implemented; live OAuth acceptance remains environment-dependent |
| Blogger onboarding | Start PKCE authorization, handle app callback, display inbox guidance | Main Worker and D1 | Implementation in review |
| Blogger discovery | Display every writable blog and refresh after app resume | Main Worker | Implemented |
| Publishing | Compose and submit member-owned content | Main Worker and each member's Blogger account | Integrated |
| Feed and social graph | Render unified feed, follow, reactions and comments | Main Worker | Integrated |
| Notifications | Render inbox, mark notices read, execute Blogger setup actions | Main Worker | Implementation in review |
| Public media | Upload and play member-owned Blogger media | Main Worker and Blogger | Integrated; provider/device acceptance remains |
| Federation | Render public federated references and interactions | Main Worker and Federation protocol library | Contract-bound |
| Ranking | Render ordered results returned by Main | Main Worker and Actions Rank | Contract-bound |

## Release requirements

- Keep all account identity, authorization, Blogger tokens, publishing and synchronization on Main.
- Keep the Flutter and web product behavior aligned through the central API contracts.
- Register native OAuth callback routes in generated Android platform scaffolding and test the manifest generator.
- Verify real Google authorization, multi-blog discovery, post ingestion, notification actions and media playback on a physical Android device before claiming production acceptance.
- Keep private media disabled unless Main attests encrypted storage and recipient authorization.
