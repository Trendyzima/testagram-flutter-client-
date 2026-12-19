# Flutter authentication and scale readiness

## Authentication contract
- Main Worker is the only identity/session authority. Flutter never receives Google access or refresh tokens.
- Google OIDC uses the system browser, state/nonce and S256 PKCE, then the fixed `testagram://oauth/callback` URI.
- The app stores only the rotating Testagram refresh token in platform secure storage; short-lived access tokens remain memory-scoped.
- Callback codes are one-time and short-lived. Refresh-token reuse revokes the affected mobile session.
- Blogger authorization is a separate Main flow and must never be treated as app sign-in.
- Deep links preserve route intent. Google-only mode explains email/password reset or verification links without treating them as Google recovery tokens.
- Never log authorization codes, state, nonce, access tokens, refresh tokens, email recovery tokens or private profile payloads.

## UI acceptance
- Small Android screens, keyboard-open layouts, large text, landscape and tablet widths.
- Loading, provider cancellation, offline, expired state, invalid callback, replayed callback, refresh failure and signed-out states.
- Google CTA is clear and singular; new member registration is automatic through the same Main flow.
- Screen reader labels, minimum touch targets, reduced motion and dark/light themes.
- Existing member profile/history survives re-authentication; logout clears local session material.

## Scale behavior
- Use bounded page sizes and opaque cursors returned by Main; do not fetch every feed page eagerly.
- Cancel stale requests when routes change; deduplicate in-flight reads and avoid duplicate writes on retry.
- Backoff with jitter on retryable network errors; respect Retry-After and do not retry authentication/validation failures blindly.
- Media playback is direct from verified Blogger origins and must support HTTP ranges. Never proxy video bytes through the app API.
- Telemetry must be privacy-minimized and must never include auth tokens or message contents.

A million registered users is a platform target, not a mobile-client benchmark. Validate with seeded test accounts, paginated large feeds, cold-start/session restoration tests and sustained request simulations against Main.

## Quote and social mutation ownership
- A quote is a new Blogger post on a writable blog owned by the signed-in member, not a repost toggle.
- The client loads only Main-returned ADMIN/AUTHOR blogs and lets the member choose when more than one is connected.
- Main validates the canonical original post, checks its visibility and block relationship, derives original title/author itself, and records the quote relationship only after Blogger confirms the new post.
- If no writable member-owned blog exists, the client prompts the member to connect one and does not claim success or mutate the original post.
- Likes, replies and reposts continue to use the canonical generated Testagram API payloads; do not reintroduce legacy emoji/content payload shapes.
