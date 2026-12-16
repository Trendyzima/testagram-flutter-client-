# Flutter production deployment boundary

**Status: production deployment is not authorized from this repository.**

The authoritative production source for `testagram.site` and `www.testagram.site`, including frontend/API ownership, Cloudflare Worker/D1, DNS/hosting configuration and release verification, is [`Trendyzima/blogger-and-GitHub-`](https://github.com/Trendyzima/blogger-and-GitHub-).

This Flutter repository may build and test preview artifacts. It must not independently deploy, detach, reconfigure or replace the production domains, Worker routes, DNS, OAuth configuration or production secrets.

## Current integration blocker

The Main Worker currently uses its signed `flixnet_session` cookie and Google OAuth routes. The Flutter client still expects native password endpoints and bearer-token refresh routes that are not present in the inspected Main Worker. A successful Flutter web build cannot resolve this protocol mismatch.

Do not deploy this Flutter bundle to the production domains until:
1. Main implements and tests a PKCE-bound mobile OAuth/session bridge.
2. Main publishes a versioned mobile API contract.
3. Flutter implements that exact contract and removes unsupported parallel identity assumptions.
4. Blogger connected-blog ownership, text/photo/native-video publishing and feed parity pass authenticated staging tests.
5. The Main repository's production release workflow deploys and verifies the approved artifact.

## Safe local/preview build

Use only an isolated staging origin when exercising authenticated routes:

```sh
flutter pub get
flutter analyze
flutter test --reporter expanded
flutter build web --release --dart-define=TESTAGRAM_API_URL=https://your-isolated-staging-api.example
```

Never include provider credentials, signing keys, refresh tokens or service tokens in Flutter build variables. A preview build, mock test, or successful CI run is not production acceptance.

## Canonical integration plan

See [`four-repository-integration.md`](four-repository-integration.md) for the verified incompatibility matrix, Main-owned API requirements, Flutter migration and release gates.
