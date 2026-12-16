# Blogger-native video playback

The Flutter video feed uses the Main Testagram Worker public inventory:

- GET /api/public/videos is the only public video feed endpoint.
- Public video bytes remain on the creator's connected Blogger blog.
- Direct Blogger-hosted MP4, M4V, WebM, OGV and OGG files are played by Flutter's video_player native platform decoder. It requests the original HTTPS Blogger URL; there is no YouTube iframe, HLS manifest, second video origin, or VPS relay.
- Signed https://www.blogger.com/video.g?token=... items are opaque Blogger-native player sessions. The app validates the Blogger origin and opens Blogger's own player rather than trying to reverse-engineer or proxy the token.
- Seeking is enabled through VideoProgressIndicator; buffering and playback failures are surfaced with retry feedback.
- External YouTube and Vimeo embeds are not promoted into the Testagram public video feed.

The old /api/video/* creator-channel and HLS service client was removed. Legacy public media upload methods now reject public visibility; the feed composer hands public-media publishing to the shared Testagram Blogger web workflow. The private upload path fails closed unless the server explicitly attests encrypted storage.

## Acceptance tests

test/core/blogger_video_feed_test.dart verifies the Main feed envelope, direct Blogger file extraction, Blogger video.g fallback, and rejection of YouTube-only posts.

A green Flutter build does not prove a real Blogger upload or production playback. Those require a connected Google account, an owned Blogger blog, and a real published Blogger video acceptance run.
