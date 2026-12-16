# Deprecated integration contract

This document described a historical multi-service architecture and is **not an authoritative Testagram integration contract**.

The owner-approved integration set is now exactly four repositories:
- `Trendyzima/blogger-and-GitHub-` — Main production platform and sole production authority.
- `Trendyzima/federation` — ActivityPub protocol primitives.
- `Trendyzima/actions-rank` — cross-repository CI/contracts only.
- `Trendyzima/testagram-flutter-client-` — Android/mobile client only.

Do not use the old service list, hostnames, authentication routes, endpoint inventory, storage model, deployment assumptions or runtime architecture in this historical document to implement new features or configure production.

The current authoritative Flutter ownership, verified Main-vs-Flutter API gaps, Blogger-first media rules and integration sequence are maintained in [`four-repository-integration.md`](four-repository-integration.md).

Main remains the canonical authority for Google identity, account authorization, each creator's own Blogger publishing destination, social records, feed orchestration, production domains and release. Flutter must call Main's public API only. Federation is not a direct mobile API, and Actions Rank is not a runtime.
