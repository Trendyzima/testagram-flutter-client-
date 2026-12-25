# Android staging acceptance

These workflows exercise the real Flutter AuthScreen and Backend APIs on an Android emulator. They are staging-only and do not publish to Google Play.

## Required GitHub environment

Create or configure the protected GitHub Actions environment named `staging`.

**Backend provisioning prerequisite:** the authoritative Main repository defines the intended production Worker as `blueski-api` in `wrangler.toml`, with the existing production D1 database `flixnet-social`. The live `api.blueski.top` route remains on the legacy `flixnet-api` until a separately verified production cutover is completed. The current `blueski-api` workers.dev staging deployment is not an Android QA backend: it shares the production `flixnet-social` database and therefore does not provide isolated test data. Do not use that Worker, the production API, or any production hostname for Android staging.

The internal-QA build must remain blocked until a separate staging Backend is deployed with its own isolated D1 database, non-production credentials, and verified lifecycle/cleanup. Do not point QA at production or the production-D1-backed staging Worker merely to make the build green.

Set the environment variable:

- `TESTAGRAM_STAGING_API_URL`: the HTTPS origin of the separately deployed staging Backend with isolated data. Do not use `https://api.testagram.site`, `https://api.flixnet.testagram.site`, `https://api.blueski.top`, `https://blueski.top`, or the current `blueski-api.*.workers.dev` deployment.
- `TESTAGRAM_STAGING_D1_DATABASE_ID`: the UUID of the dedicated staging D1 database.
- `TESTAGRAM_PRODUCTION_D1_DATABASE_ID`: the UUID of the existing production `flixnet-social` database. The workflows reject staging when these UUIDs are missing, malformed, or equal.

Set these environment secrets:

- `TESTAGRAM_STAGING_SIGNUP_EMAIL`: the previously designated controlled mailbox `testagramreels@gmail.com` (base address, without a plus alias). The signup workflow appends a unique `+tgqa<run-id>` alias.
- `TESTAGRAM_STAGING_SIGNUP_PASSWORD`: a staging-only password of at least 12 characters.
- `TESTAGRAM_STAGING_AUTH_EMAIL`: after signup, set this to the exact alias printed in the signup workflow summary.
- `TESTAGRAM_STAGING_AUTH_PASSWORD`: set this to the same staging-only password used for signup.
- `TESTAGRAM_STAGING_VERIFICATION_TOKEN`: optional one-time token copied from the `token` query parameter in the actual verification URL delivered to the controlled mailbox. Set it before the first authenticated workflow run to consume the link token through the app's real `/api/auth/verify-email` client, then remove the secret immediately after the successful run. Never paste the full link or token into chat, logs, or a PR.

Do not reuse a production account or production password.

## Run the real mailbox signup

1. Open Actions and run **Android staging real-mailbox signup** using the `staging` environment.
2. The emulator opens the real AuthScreen, submits a new public signup to the staging Backend and waits for the app to reach its email-verification state.
3. Copy the generated recipient alias from the workflow summary.
4. Check that exact address in the controlled Gmail mailbox. Confirm the message arrived from Testagram and that its verification link is valid.
5. Open the verification link and complete the Backend verification flow. Do not treat the app's “email queued” response as proof of delivery or verification.
6. Set `TESTAGRAM_STAGING_AUTH_EMAIL` to the generated alias and `TESTAGRAM_STAGING_AUTH_PASSWORD` to the signup password.

The workflow uses Gmail plus-addressing. Use a mailbox that supports plus aliases. Each run creates a new staging account; these accounts are intentionally not production accounts.

## Run authenticated Android acceptance

Run **Android staging authenticated integration** with the same `staging` environment.

The Android emulator test verifies:

- Real Backend login through the Flutter AuthScreen.
- Secure refresh-token persistence and session restoration after client restart.
- Refresh-token rotation and profile validation.
- Text post creation, readback and authenticated latest-feed visibility.
- PNG upload, Backend media verification, attachment to an owned post and readback.
- MP4 upload, Backend media verification, attachment, video classification and readback.
- Text, image and video post visibility in the authenticated latest feed.
- Followers-only and private posts attach private media; unauthorized viewers cannot obtain a playable/download URL, while an eligible follower or author can read the media.
- Public media cannot be attached to a followers/private post, and private media cannot be attached to a public post.
- Logout revocation and rejection of the old access token.

A successful signup workflow alone does not prove the mailbox received the message. A successful authenticated workflow alone does not prove a new signup can receive and consume email verification.

## Release boundary

- Android only. No iOS release.
- Internal QA signing keys are disposable and must never be used for Google Play.
- Production AAB signing must use the permanent Android upload keystore and its four protected secrets.
- These staging workflows do not upload artifacts to Google Play and do not establish production readiness.
