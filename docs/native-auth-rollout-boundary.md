# Native authentication boundary

Main is the sole production identity and session authority for Testagram.

Flutter's Android client uses `MainMobileAuthClient`:
- System-browser Google sign-in through `/auth/google/mobile/start`.
- PKCE-bound `testagram://oauth/callback` handoff and one-time authorization-code exchange at `/api/mobile/auth/exchange`.
- Capability-gated Main email/password signup and login through `/api/auth/signup` and `/api/auth/login`.
- Email verification and resend through `/api/auth/verify-email` and `/api/auth/resend-verification`.
- Password recovery through `/api/auth/forgot-password` and `/api/auth/reset-password`.
- Email/password controls are hidden unless `GET /api/auth/capabilities` says Main has enabled them. Google OIDC remains available independently.
- Email/password signup requires 18+ confirmation and versioned Terms/Privacy acceptance. The account remains pending until email ownership is verified.
- Passwords and verification/reset tokens are stored only as hashes in Main. Password reset revokes all web and mobile sessions.
- Main links a verified Google identity to an existing verified email/password member with the same email; it does not create a duplicate member.
- Native email/password login sends `X-Testagram-Client: mobile` and receives the same opaque access and rotating refresh token pair as Google OIDC.
- Main issues 15-minute access tokens and 30-day rotating refresh tokens. Refresh-token replay revokes the mobile session.
- Flutter stores only the refresh token in Android secure storage; access tokens remain in memory. Google provider tokens never enter the app.

The email/password capability remains disabled by default until the Testagram sender domain is verified and the Main Worker transactional mail secret is configured. This prevents UI controls from advertising unsupported delivery.

The legacy `NativeAuthClient` is retained for compatibility tests and migration support; the production app uses `MainMobileAuthClient`. Both clients call Main-owned routes and Main mobile session endpoints. No secondary backend or identity provider owns registration, login, verification or recovery.

Optional protected-capability identity review is separate from ordinary account creation. Standard registration does not require a government ID document, ID number or selfie.

See [main-worker-mobile-integration.md](main-worker-mobile-integration.md).
