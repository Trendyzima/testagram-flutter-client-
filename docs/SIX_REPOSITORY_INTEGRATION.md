# Six-repository integration boundary

This file supersedes earlier Flutter README descriptions of a separate Backend, CDN and Data Centre as required runtime dependencies for the owner-directed six-repository architecture.

- Public product API and authorization: only the Cloudflare Worker in `Trendyzima/blogger-and-GitHub-`.
- Canonical public binary media: each member's own authorized Blogger blog.
- Flutter responsibility: native UI, local file selection, permissions, upload progress, retry UX, secure Testagram session storage and Blogger-native player presentation.
- Flutter must not upload to object storage, call a separate Go Backend, call a CDN upload API, or implement provider upload logic itself.
- Flutter sends local media to the single Main Worker media coordinator using the released public API contract. It attaches only verified owner-bound Blogger asset IDs/references returned by Main.
- Image flow uses Main's Mail2Blogger ingestion; video flow opens the member's exact Blogger draft/editor and returns for exact-post synchronization. A prepared draft is not proof of uploaded video.
- Blogger video playback uses the validated original Blogger CDN URL or native Blogger iframe; preserve range/seek behavior and opaque player tokens. Do not proxy video bytes through Main or this repository.
- Private-message/private-community media is not sent to public Blogger URLs. Such attachment controls remain unavailable until private storage is explicitly approved and secured.
- Never ship Google refresh tokens, Mail2Blogger secrets, Gmail/Blogger credentials, Worker secrets or service credentials in the app.

No standalone backend, CDN, storage node, queue or identity service is required by this client. Unsupported routes must fail visibly; never fake success.
