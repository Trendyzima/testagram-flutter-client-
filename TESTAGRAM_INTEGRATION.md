# Testagram eight-repository integration

This repository owns the native Android/mobile experience only.

## Contract
Flutter consumes the reviewed, versioned API surface from `Trendyzima/testagram-api` and sends product requests to the sole Main runtime, `Trendyzima/blogger-and-GitHub-`. It does not own identity, OAuth provider tokens, social records, ranking authority, Blogger publishing authority, federation state, media bytes or a second backend.

## Eight repositories
- Main: sole production UI/API/Worker/D1 and account authority.
- Flutter: native UX, device permissions, secure client session storage and native media playback.
- API: OpenAPI, DTOs, SDKs and compatibility.
- Actions Rank: CI and offline evaluation.
- Federation: protocol library/conformance.
- CDN: Blogger-origin range/cache/authorization fixtures.
- The Algorithm: ranking logic/evaluation inputs, never a separately hosted production service.
- Community Notes: note/rating concepts and schemas; Main authorizes and serves product data.

## Protected invariants
Do not alter working authentication/OIDC/session flows as part of social feature integration. Never store Google provider credentials in the app. Never call a retired backend or data-centre service. Preserve member-owned Blogger blog/post IDs and route Blogger publishing through Main. Keep direct Blogger video playback and Blogger's native token player behavior; no YouTube/Vimeo fallback or alternate public media bucket.

New screens for discovery, communities, Q&A, notes, commerce, messaging and federation must be backed by contracted Main APIs; do not ship UI-only mock functionality as complete.
