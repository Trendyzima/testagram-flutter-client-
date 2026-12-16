# Native authentication boundary

The production identity authority is Main's Google OAuth flow in `Trendyzima/blogger-and-GitHub-`.

Flutter's Android client uses `MainMobileAuthClient`:
- System-browser Google sign-in through `/auth/google/mobile/start`.
- PKCE-bound `testagram://oauth/callback` handoff.
- One-time authorization-code exchange at `/api/mobile/auth/exchange`.
- 15-minute Main-issued access tokens and rotating refresh tokens.
- Android secure storage for refresh credentials and pending PKCE verifier/state.
- Server-side refresh replay detection and device-session revocation.

The legacy `NativeAuthClient` remains for historical tests/porting and is not the Android production identity flow. Do not expose its native email/password endpoints as supported mobile sign-in unless Main explicitly adds and tests those routes.

Google provider tokens, OAuth secrets and Blogger access tokens never enter the Flutter bundle. Main validates Google identity and connected-blog ownership. Email string equality alone must never link accounts.

See [`main-worker-mobile-integration.md`](main-worker-mobile-integration.md).
