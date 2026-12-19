# Authentication and media circuit

## Production member identity

The production identity authority is the Main Worker in `Trendyzima/blogger-and-GitHub-`. Flutter's default `MainMobileAuthClient` uses Main's Google OIDC flow; it does not call a separate Backend identity runtime.

1. The member chooses **Continue with Google** to sign in or **Create account with Google** to register.
2. Flutter opens Google's system browser through `GET /auth/google/mobile/start`, using S256 PKCE and a one-time state/verifier pair.
3. Main validates Google's signed ID token, issuer, audience, expiry, immutable subject and verified email.
4. Main resolves the existing Testagram member or provisions a new permanent member ID, private verified-email identity, media identity and profile. Email equality alone never merges accounts.
5. Main redirects to `testagram://oauth/callback` with a short-lived, single-use code. Flutter exchanges it through `POST /api/mobile/auth/exchange`.
6. Flutter stores only the rotating refresh credential in platform secure storage. The short-lived access token stays in memory.
7. On app restart or expiry, Flutter refreshes through Main and validates the current member session before opening the authenticated shell.

The historical `NativeAuthClient` email/password adapter is not the production Main identity path. Do not route the default app to its signup/login/password-reset endpoints unless Main explicitly implements and contract-tests those routes.

## Registration and optional integrations

A first verified Google sign-in creates a basic Testagram account. The member receives a stable Main-owned user ID and profile without needing a Blogger blog or a Blogger OAuth grant.

Blogger is a separate optional publishing connection. A member can use feeds, profiles, follows and other ordinary Testagram features without connecting Blogger. Connecting Blogger later authorizes only the blogs the member chooses and must not change their Testagram user ID.

Ordinary account creation and access never require government ID, selfie, identity evidence, manual review or identity approval. Any separately approved identity-assurance workflow may gate only explicitly designated sensitive capabilities.

## Sessions and sign-out

- Main issues 15-minute opaque mobile access tokens and 30-day rotating refresh tokens; D1 stores hashes.
- Refresh-token reuse revokes the affected device session.
- Flutter sign-out calls Main's mobile logout endpoint and clears the local refresh credential.
- Web sign-out revokes the current signed HttpOnly session cookie.
- Main does not yet expose a public all-device session inventory or logout-all operation. The UI must not claim that current-device sign-out revokes other devices.

## Cross-repository boundaries

- Main owns member identity, account lifecycle, authorization, profile ownership, publishing and media lifecycle.
- Flutter is a native client and playback consumer of Main's public API.
- API contracts owns OpenAPI, route inventory, SDKs and compatibility checks; it is not a runtime.
- Federation owns ActivityPub protocol primitives and conformance; it consumes Main's stable actor/user mapping and never creates or merges members.
- Actions Rank evaluates ranking quality through GitHub Actions only and must not receive member IDs, credentials or private reading histories.
- CDN is compatibility/delivery tooling only; it is not an account, identity, session or canonical media authority.

## Acceptance boundary

Widget tests and mocked HTTP contracts do not prove live provider sign-in. Staging acceptance must exercise a real Google account for both first-time registration and returning sign-in, verify the PKCE callback, confirm D1 session creation and profile resolution, test refresh rotation and replay revocation, and verify current-device sign-out. Also verify that a first-time member reaches Testagram without Blogger authorization and can later connect their own existing blogs without duplicate synchronization. Production deployment requires the approved Main release workflow and post-deploy verification.
