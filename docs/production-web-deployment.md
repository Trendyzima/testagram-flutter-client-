# Production deployment boundary

This repository is the Android/mobile client and does not own the Testagram production website.

The authoritative source and release owner for `testagram.site`, `www.testagram.site`, the production API, Cloudflare Worker/D1, DNS, HTTPS and production monitoring is [`Trendyzima/blogger-and-GitHub-`](https://github.com/Trendyzima/blogger-and-GitHub-).

Flutter CI may generate preview web artifacts and Android QA artifacts. It must not independently deploy, detach, reconfigure or replace the production domains, Worker routes, DNS, OAuth secrets or production data.

Android store releases require the existing `com.testagram.app` application ID, the registered permanent upload key and the owner's release approval. QA APK/AAB builds are not production-signed.

See [`main-worker-mobile-integration.md`](main-worker-mobile-integration.md) for mobile OAuth, Blogger publishing and real-device acceptance gates.
