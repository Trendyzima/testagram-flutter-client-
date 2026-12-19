# Testagram deep-link routing contract

## Supported destinations

| Destination | Canonical URL | App action |
|---|---|---|
| Public username profile | `https://blueski.top/@{username}` or `/u/{username}` | Resolve username through the authenticated Backend, then open the canonical profile UUID |
| UUID profile | `https://blueski.top/profile/{user_id}` | Open the profile using the canonical UUID |
| Wallet | `https://blueski.top/wallet` | Open the wallet landing screen only |
| Hashtag timeline | `https://blueski.top/tags/{tag}` | Open the Backend privacy-filtered hashtag timeline |
| Public creator channel | `https://blueski.top/channel/{channel_id}` or `/channels/{channel_id}` | Open the public creator channel and its ready public videos through the canonical Backend API |
| Post and thread detail | `/post/{post_id}` and `/threads/{thread_id}` | Open Backend-authorized post or thread detail |

The native Testagram scheme supports `testagram://profile/{username}`, `testagram://tag/{tag}`, `testagram://channel/{channel_id}` and `testagram://wallet` when a platform runner explicitly registers it.

## Native OAuth callbacks

The Android release workflow generates the platform runner and applies the Testagram-owned deep-link policy through `tool/configure_native_push_platforms.py`. That script must register both callback paths as separate VIEW intent filters on the generated MainActivity:

- `testagram://oauth/callback` receives the one-time Main mobile sign-in code.
- `testagram://oauth/blogger/callback` receives the result of a Main-owned, user-bound Blogger authorization transaction. The callback contains only the namespaced state and completion status; Google access and refresh tokens remain on Main.

The callback state is namespaced with `testagram_mobile_blogger_v1_` so the Worker can distinguish the mobile Blogger callback from ordinary web Google OAuth callbacks that share the same registered Google redirect URI. Manifest generation is idempotent and covered by `tool/test_configure_native_push_platforms.py`.

## Security and authorization

- Only `https://blueski.top`, `https://www.blueski.top`, the registered `testagram:` scheme and local application route names are accepted.
- Non-HTTPS web URLs, unknown hosts, user-info URLs, fragments, query strings, malformed handles and unsupported paths are rejected.
- Username resolution uses `testagram.social.profile.resolve`; Backend discoverability, protected-account, accepted-follow and block checks remain authoritative.
- The incoming destination is carried through the authentication gate. A deep link never grants access to a private profile or bypasses session validation.
- Wallet links are navigation-only. They cannot specify recipient, amount, phone number, checkout ID or payment operation. No wallet movement can be initiated by opening a link.

## Wallet retry safety

- The normalized Kenyan Safaricom phone, KES amount and idempotency key are persisted in secure storage before the first request.
- A retry of an ambiguous request reuses the same key and exact payload.
- The Backend binds each key to its original payload and supports owner-scoped status recovery by that key.
- A new, different deposit is blocked while a previous request remains ambiguous.
- An STK Push is not settlement. The displayed balance remains the Backend ledger balance until provider-verified settlement commits.

## Platform association release gates

This repository currently has Dart client sources but no Android or iOS runner projects. Before native deep links can be accepted:
- Android must host a verified `/.well-known/assetlinks.json` matching the release package and signing certificate.
- iOS must host `/.well-known/apple-app-site-association` and ship the matching Associated Domains entitlement.
- Cold-start and warm-start link delivery must be tested on signed Android and iOS builds.
- Web routing, this Dart parser and a successful web build do not prove native App Links or Universal Links.

## Remaining link coverage

Individual notification deep links and remote ActivityPub object URLs are not yet implemented. Destination-level notification and Federation settings routes, public profiles, posts, threads, hashtags, lists, wallet and creator channels are supported. No link may render content that the authenticated viewer could not otherwise read.
