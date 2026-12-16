# Native mail client boundary

The Flutter client does not send account-verification email and does not own mail transport.

- Registration, email-code verification, resend, login and password recovery are Backend API operations.
- Flutter submits user input to the documented public Backend API and renders the Backend's explicit result state.
- The client must not contain an email-provider SDK, provider API key, SMTP implementation, relay hostname/credentials, sender-address override, or direct mail-provider HTTP request.
- The client must never display "email sent" merely because a request was queued. It must display the Backend response accurately and allow safe resend behavior.
- Email delivery is owned by the Main Testagram Worker native outbox and GitHub Actions-managed operational workflows. Cloudflare handles DNS and authenticated inbound bounce feedback.

Future authentication UI changes must extend the existing Backend API contract and must not create a client-side mail transport or provider fallback.
