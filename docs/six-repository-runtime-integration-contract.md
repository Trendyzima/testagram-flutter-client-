> **HISTORICAL / SUPERSEDED — NOT THE CURRENT CLIENT OR DEPLOYMENT CONTRACT.** This file describes an obsolete six-repository topology. The current fusion mesh has ten integrated nodes: nine core repositories plus the supporting Data Centre node. Use [`TESTAGRAM_INTEGRATION.md`](../TESTAGRAM_INTEGRATION.md) for current Flutter ownership and [`Trendyzima/testagram-api`](https://github.com/Trendyzima/testagram-api) for the canonical versioned contracts. Main (`blogger-and-GitHub-`) is the sole product runtime and identity/API authority; Flutter is a client; the VPS exception is only bounded metadata-only Blogger video-feed staging with a four-hour maximum scratch TTL. Do not use the six-repository list below to route production traffic, deploy a backend, or provision media storage.

# Deprecated multi-service runtime contract

**Status: historical document; superseded. Do not use this file to determine repository count, runtime ownership, API routing, media storage, or deployment.**

The current ownership map is maintained in [`TESTAGRAM_INTEGRATION.md`](../TESTAGRAM_INTEGRATION.md) and the current ten-node topology is documented in Main's [`REPOSITORY_FUSION_MESH.md`](https://github.com/Trendyzima/blogger-and-GitHub-/blob/main/docs/REPOSITORY_FUSION_MESH.md).

The approved six-repository set is:

1. `Trendyzima/blogger-and-GitHub-` — sole Testagram product runtime, production Worker/D1, identity, authorization, publishing, media lifecycle, feeds and deployment authority.
2. `Trendyzima/testagram-flutter-client-` — native client, device UX, local media selection and playback; consumes Main APIs.
3. `Trendyzima/testagram-api` — versioned OpenAPI contracts, schemas and SDKs; no product runtime.
4. `Trendyzima/actions-rank` — ranking integration contracts, immutable source pins and cross-repository CI; no product runtime.
5. `Trendyzima/federation` — ActivityPub protocol primitives and conformance tests; no product runtime or media storage.
6. `Trendyzima/cdn-` — Blogger-origin compatibility specifications and tests only; no deployed CDN, proxy, storage or byte relay.

## Runtime and media boundaries

- Main is the only product/runtime and the only authority for member identity, authorization, connected Blogger blogs, publishing, feed data, media ownership and production deployment.
- Each member publishes through their own connected, writable Blogger blog. Blogger is the canonical binary host for Testagram-authored public images and videos; Main stores verified metadata and references, not media bytes.
- Flutter uses Main's authenticated APIs and the shared API SDK. It must not create a second backend or use Blogger credentials directly.
- API, Actions Rank, Federation and CDN remain contract/protocol/verification components within their stated boundaries. None may become a second product runtime or canonical media store.
- Private, followers-only, encrypted and private-community attachments must fail closed while Blogger public-origin media is the canonical host.

## Flutter acceptance boundary

Flutter's current implementation contract is [`main-worker-mobile-integration.md`](main-worker-mobile-integration.md), with the six-repository API/media contract in [`SIX_REPOSITORY_INTEGRATION.md`](SIX_REPOSITORY_INTEGRATION.md).

A feature is not complete merely because its screen or mock test exists. Verify the Main route and OpenAPI contract, SDK call, real client behavior, ownership/privacy checks, and real-device acceptance where required. Keep production deployment and live Blogger/Android acceptance distinct from CI.

This file remains only as a historical pointer so old links do not silently imply that the former four-repository architecture is current.
