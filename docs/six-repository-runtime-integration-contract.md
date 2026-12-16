# Deprecated multi-service runtime contract

This document described a historical architecture and is not an implementation authority.

The approved integration set is exactly four repositories:
- `Trendyzima/blogger-and-GitHub-`: sole production application, Worker/D1, identity, publishing and deployment authority.
- `Trendyzima/federation`: ActivityPub protocol primitives used by Main.
- `Trendyzima/actions-rank`: cross-repository CI/contracts only.
- `Trendyzima/testagram-flutter-client-`: Android/mobile client only.

Do not implement the historical six-repository service list, endpoint inventory, hostnames, authentication, storage or deployment assumptions. Flutter uses Main's Google OAuth mobile session bridge and public Blogger-first APIs. It does not call separate identity, backend, storage, federation or algorithm services.

The current contract is [`main-worker-mobile-integration.md`](main-worker-mobile-integration.md).