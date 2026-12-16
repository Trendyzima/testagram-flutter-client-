# Flutter source and integration policy

Flutter is the Android/mobile presentation client for the owner-approved four-repository Testagram architecture.

- Main repository owns the production API, identity, social records, Blogger publishing, canonical media and release.
- Federation supplies ActivityPub protocol primitives to Main; the mobile client never calls Federation directly.
- Actions Rank owns cross-repository CI and contract assertions only.
- Flutter owns Android UI, device integrations and a typed Main public API client.

Do not import the historical multi-service runtime architecture or create a second identity/backend/storage system. Keep unrelated legacy feature code isolated until Main publishes an equivalent supported API; do not make unsupported endpoints appear successful with mocks or empty data.

Main's Blogger-first publishing is canonical. Each user can publish only to a blog Main confirms they own or have author/admin rights on. Photos and Blogger-native video must be verified by Main against Blogger before the final post is published.

See [`main-worker-mobile-integration.md`](main-worker-mobile-integration.md).
