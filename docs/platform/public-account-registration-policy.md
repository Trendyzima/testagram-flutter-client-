# Public account registration and identity-review separation

## Permanent default policy

Ordinary Testagram account creation uses Main Worker's Google OIDC flow. A first verified Google identity is provisioned as a permanent Testagram member with a stable Main-owned user ID, verified private email identity, media identity and profile. Returning members sign in to the same Testagram identity using the same verified Google subject.

Blogger authorization is a separate optional publishing integration. A member must be able to create an account, sign in, use ordinary Testagram features and sign out without owning or connecting a Blogger blog.

Ordinary Testagram account creation MUST NOT require identity evidence submission, manual identity review, or two-person identity approval. Google verifies the member's sign-in identity; it is not a government identity-review workflow.

## Production client boundary

- The production app defaults to `MainMobileAuthClient`.
- Main mobile sign-in opens Google in the system browser, uses S256 PKCE, and exchanges a one-time code through Main.
- Main provisions new members and issues revocable, rotating device sessions.
- The historical `NativeAuthClient` email/password adapter is not the production Main identity flow. Do not expose its signup, password login or password-reset actions as supported production routes unless Main explicitly adds and tests them.
- Email remains private account metadata. Never use it as a public username, federation actor ID or media owner key.

Identity assurance is a separate, optional workflow. It may be required later for a specifically documented high-risk capability, regulated operation, or privileged role. It MUST NOT be used as a blanket prerequisite for ordinary registration or basic account access.

## Build-time lock

The public identity application UI is deliberately disabled in all builds:

- `AppConfig.enableIdentityRegistrationUi` is a source constant set to false.
- `AuthScreen` ignores caller-supplied identity enrollment flags.
- The retired `TESTAGRAM_IDENTITY_REGISTRATION_UI_ENABLED` dart-define and environment variable are rejected by the production build script.
- `tool/identity-registration-build-guard.sh` is run by CI and the Pages build.
- Production account-creation readiness must verify the Google OIDC/PKCE journey and must not expect an identity-review denial.

Do not remove or weaken this guard as part of routine dependency updates, Flutter regeneration, platform scaffolding, release builds, or deployment work.

## Re-enabling identity enrollment

Re-enabling public identity enrollment is a security/product policy change, not a build toggle. It requires an explicit reviewed source change, updated policy documentation, tests demonstrating that ordinary signup remains independent, and an explicit owner-approved pull request. No CI variable, build argument, flavor, or deployment secret may silently turn it on.

This policy does not authorize automatic identity approval, administrator provisioning, privilege escalation, or bypassing server-side authorization.

## Six-repository compatibility boundary

Main is the sole identity and account-lifecycle authority. Flutter consumes Main's public API. API contracts documents Main's routes and SDK compatibility. Federation consumes Main's stable actor mapping without creating or merging members. Actions Rank performs ranking evaluation only and receives no private identity/session data. CDN compatibility tooling never authenticates members or decides account access.

The client must never make government ID, an ID number, a selfie, identity evidence, manual identity review or identity approval a form field, route prerequisite, navigation guard or retry condition for ordinary registration or sign-in. Optional identity-assurance errors must not be translated into a basic-account registration failure.
