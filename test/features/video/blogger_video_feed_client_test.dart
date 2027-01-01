import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/blogger_video_social_api.dart';
import 'package:testagram/features/video/blogger_video_feed_screen.dart';

void main() {
  testWidgets('empty Blogger Reels state offers a retry after background indexing', (tester) async {
    final api = _FakeBloggerVideoApi();
    await tester.pumpWidget(MaterialApp(home: BloggerVideoFeedScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('No Blogger or followed Fediverse videos are ready yet.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('parses Blogger public video feed and ignores non-Blogger sources', () async {
    final api = _FakeBloggerVideoApi(feed: {
      'feed': {
        'entry': [
          {
            'provider': 'blogger',
            'id': {r'$t': 'https://creator.blogspot.com/2026/12/video.html'},
            'title': {r'$t': 'My Blogger video'},
            'content': {r'$t': '<div><p>A short clip from the creator.</p></div>'},
            'author': [{'name': {r'$t': 'Creator'}}],
            'link': [{'rel': 'alternate', 'href': 'https://creator.blogspot.com/2026/12/video.html'}],
            r'media$thumbnail': {'url': 'https://blogger.googleusercontent.com/thumb.jpg'},
          },
          {
            'provider': 'youtube',
            'id': {r'$t': 'https://youtube.com/watch?v=abcdefghijk'},
            'title': {r'$t': 'External video'},
          },
        ],
      },
    });
    final client = BloggerVideoFeedClient(api);
    final posts = await client.loadVideos();
    expect(posts, hasLength(1));
    expect(posts.single.title, 'My Blogger video');
    expect(posts.single.author, 'Creator');
    expect(posts.single.description, 'A short clip from the creator.');
    expect(posts.single.postKey, 'https://creator.blogspot.com/2026/12/video.html');
    expect(posts.single.thumbnailUrl, 'https://blogger.googleusercontent.com/thumb.jpg');
    expect(api.lastMaxResults, 30);
    expect(api.lastStartIndex, 1);
    client.close();
  });

  test('merges playable ActivityPub videos with Blogger videos in published order', () async {
    final api = _FakeFederatedBloggerVideoApi(
      feed: {
        'feed': {
          'entry': [
            {
              'provider': 'blogger',
              'id': {r'$t': 'https://creator.blogspot.com/video.html'},
              'title': {r'$t': 'Blogger clip'},
              'published': {r'$t': '2026-12-26T10:00:00Z'},
              'link': [{'rel': 'alternate', 'href': 'https://creator.blogspot.com/video.html'}],
            },
          ],
        },
      },
      discovery: {
        'posts': [
          {
            'id': 'https://remote.example/objects/video-1',
            'objectId': 'https://remote.example/objects/video-1',
            'url': 'https://remote.example/@alex/video-1',
            'actorUrl': 'https://remote.example/users/alex',
            'title': 'A Fediverse video',
            'author': 'Alex',
            'handle': '@alex@remote.example',
            'published': '2026-12-27T10:00:00Z',
            'personalized': true,
            'liked': true,
            'boosted': false,
            'likes': 12,
            'replies': 3,
            'reposts': 4,
            'attachments': [
              {
                'type': 'Video',
                'url': 'https://media.remote.example/video.mp4',
                'mediaType': 'video/mp4',
              },
            ],
          },
          {
            'id': 'https://remote.example/objects/image-1',
            'objectId': 'https://remote.example/objects/image-1',
            'attachments': [
              {
                'type': 'Image',
                'url': 'https://media.remote.example/image.jpg',
                'mediaType': 'image/jpeg',
              },
            ],
          },
        ],
        'hasMore': true,
        'nextOffset': 60,
      },
    );
    final page = await BloggerVideoFeedClient(api).loadVideoPage();

    expect(page.posts, hasLength(2));
    expect(page.posts.first.isFederated, isTrue);
    expect(page.posts.first.postKey, 'https://remote.example/objects/video-1');
    expect(page.posts.first.videoUrl, 'https://media.remote.example/video.mp4');
    expect(page.posts.first.actorUrl, 'https://remote.example/users/alex');
    expect(page.posts.first.liked, isTrue);
    expect(page.posts.first.following, isTrue);
    expect(page.posts.first.likes, 12);
    expect(page.posts.first.replies, 3);
    expect(page.posts.first.reposts, 4);
    expect(page.posts.last.origin, 'blogger');
    expect(page.hasMore, isTrue);
    expect(page.nextFederatedOffset, 60);
    expect(api.lastFederatedLimit, 60);
    expect(api.lastFederatedOffset, 0);
  });

  test('skips duplicate federated discovery when the main feed already fetched it', () async {
    final api = _FakeFederatedBloggerVideoApi(
      feed: {
        'feed': {
          'entry': [
            {
              'provider': 'blogger',
              'id': {r'$t': 'https://creator.blogspot.com/2026/12/video.html'},
              'title': {r'$t': 'Blogger clip'},
              'published': {r'$t': '2026-12-27T10:00:00Z'},
              'link': [{'rel': 'alternate', 'href': 'https://creator.blogspot.com/2026/12/video.html'}],
            },
          ],
        },
      },
      discovery: {
        'posts': [
          {
            'id': 'https://remote.example/objects/duplicate-discovery',
            'objectId': 'https://remote.example/objects/duplicate-discovery',
            'attachments': [
              {'type': 'Video', 'url': 'https://media.remote.example/duplicate.mp4', 'mediaType': 'video/mp4'},
            ],
          },
        ],
        'hasMore': true,
        'nextOffset': 60,
      },
    );
    final client = BloggerVideoFeedClient(api);
    final page = await client.loadVideoPage(includeFederated: false);

    expect(page.posts, hasLength(1));
    expect(page.posts.single.isFederated, isFalse);
    expect(api.lastFederatedLimit, isNull);
    expect(api.lastFederatedOffset, isNull);
    expect(page.nextFederatedOffset, 0);
    client.close();
  });

  test('resolves direct HTTPS ActivityPub media without routing it through Blogger resolver', () {
    final api = _FakeFederatedBloggerVideoApi();
    final client = BloggerVideoFeedClient(api);
    final post = BloggerVideoPost.fromFederated({
      'id': 'https://remote.example/objects/video-2',
      'objectId': 'https://remote.example/objects/video-2',
      'url': 'https://remote.example/@alex/video-2',
      'actorUrl': 'https://remote.example/users/alex',
      'attachments': [
        {
          'type': 'Video',
          'url': 'https://media.remote.example/video.webm',
          'mediaType': 'video/webm',
        },
      ],
    })!;

    final playback = client.resolveFederated(post);
    expect(playback.mode, BloggerPlaybackMode.remoteNative);
    expect(playback.url.toString(), 'https://media.remote.example/video.webm');
    expect(api.resolvedPostKey, isNull);
  });

  test('rejects local, private-address and reserved federated video origins', () {
    for (final url in [
      'https://localhost/video.mp4',
      'https://127.0.0.1/video.mp4',
      'https://192.168.1.10/video.mp4',
      'https://media.example.local/video.mp4',
      'https://media.nip.io/video.mp4',
    ]) {
      final post = BloggerVideoPost.fromFederated({
        'id': 'https://remote.example/objects/private-video',
        'objectId': 'https://remote.example/objects/private-video',
        'url': 'https://remote.example/@alex/private-video',
        'attachments': [
          {'type': 'Video', 'url': url, 'mediaType': 'video/mp4'},
        ],
      });
      expect(post, isNull, reason: 'Unsafe federated media URL must be rejected: $url');
    }
  });

  test('classifies opaque Blogger video.g as a consent-gated federated player reference', () {
    const tokenUrl = 'https://www.blogger.com/video.g?token=opaque-federated-token';
    final post = BloggerVideoPost.fromFederated({
      'id': 'https://remote.example/objects/blogger-video',
      'objectId': 'https://remote.example/objects/blogger-video',
      'url': 'https://remote.example/@alex/blogger-video',
      'attachments': [
        {'type': 'Document', 'url': tokenUrl, 'mediaType': 'text/html'},
      ],
    });
    expect(post, isNotNull);
    expect(post!.videoUrl, tokenUrl);
    final playback = BloggerVideoFeedClient(_FakeFederatedBloggerVideoApi()).resolveFederated(post);
    expect(playback.mode, BloggerPlaybackMode.bloggerNative);
    expect(playback.url.toString(), tokenUrl);
  });

  test('requests later Blogger Reels pages using the Main public-video offset', () async {
    final api = _FakeBloggerVideoApi(feed: {'feed': {'entry': []}});
    final client = BloggerVideoFeedClient(api);
    expect(await client.loadVideos(startIndex: 31), isEmpty);
    expect(api.lastMaxResults, 30);
    expect(api.lastStartIndex, 31);
    client.close();
  });

  test('advances the Reels cursor by raw API entries, not filtered playable posts', () async {
    final api = _FakeBloggerVideoApi(feed: {
      'feed': {
        r'openSearch$totalResults': {r'$t': '5'},
        'entry': [
          {
            'provider': 'blogger',
            'id': {r'$t': 'https://creator.blogspot.com/video-1.html'},
            'title': {r'$t': 'Valid Blogger video'},
            'link': [{'rel': 'alternate', 'href': 'https://creator.blogspot.com/video-1.html'}],
          },
          {
            'provider': 'youtube',
            'id': {r'$t': 'https://youtube.com/watch?v=abcdefghijk'},
          },
          {
            'provider': 'blogger',
            'id': {r'$t': 'javascript:alert(1)'},
          },
        ],
      },
    });
    final client = BloggerVideoFeedClient(api);
    final page = await client.loadVideoPage(startIndex: 1);

    expect(page.posts, hasLength(1));
    expect(page.rawEntryCount, 3);
    expect(page.nextStartIndex, 4);
    expect(page.hasMore, isTrue);
    client.close();
  });

  test('an empty raw Reels page stops pagination even if the reported total is stale', () async {
    final api = _FakeBloggerVideoApi(feed: {
      'feed': {
        r'openSearch$totalResults': {r'$t': '90'},
        'entry': [],
      },
    });
    final client = BloggerVideoFeedClient(api);
    final page = await client.loadVideoPage(startIndex: 31);

    expect(page.rawEntryCount, 0);
    expect(page.nextStartIndex, 31);
    expect(page.hasMore, isFalse);
    client.close();
  });

  test('resolves only range-verified direct Blogger CDN URLs for native playback', () async {
    final api = _FakeBloggerVideoApi(playback: {
      'provider': 'blogger',
      'resolved': true,
      'playerMode': 'native',
      'rangeVerified': true,
      'mimeType': 'video/mp4',
      'videoUrl': 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/clip.mp4',
    });
    final client = BloggerVideoFeedClient(api);
    final playback = await client.resolve('https://creator.blogspot.com/video-post.html');
    expect(api.resolvedPostKey, 'https://creator.blogspot.com/video-post.html');
    expect(playback.mode, BloggerPlaybackMode.native);
    expect(BloggerVideoFeedClient.isDirectBloggerUrl(playback.url), isTrue);
    client.close();
  });

  test('rejects direct Blogger media without verified byte-range support', () async {
    final api = _FakeBloggerVideoApi(playback: {
      'provider': 'blogger',
      'resolved': true,
      'playerMode': 'native',
      'rangeVerified': false,
      'mimeType': 'video/mp4',
      'videoUrl': 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/clip.mp4',
    });
    final client = BloggerVideoFeedClient(api);
    await expectLater(
      client.resolve('https://creator.blogspot.com/video-post.html'),
      throwsFormatException,
    );
    client.close();
  });

  test('resolves Blogger token player without inventing a direct media URL', () async {
    final api = _FakeBloggerVideoApi(playback: {
      'provider': 'blogger',
      'resolved': true,
      'playerMode': 'blogger_native',
      'rangeVerified': false,
      'mimeType': 'video/x-blogger-embed',
      'videoUrl': 'https://www.blogger.com/video.g?token=opaque-token',
    });
    final client = BloggerVideoFeedClient(api);
    final playback = await client.resolve('https://creator.blogspot.com/video-post.html');
    expect(playback.mode, BloggerPlaybackMode.bloggerNative);
    expect(playback.url.toString(), 'https://www.blogger.com/video.g?token=opaque-token');
    client.close();
  });

  test('accepts only Blogger native token players and rejects YouTube URLs', () {
    expect(BloggerVideoFeedClient.isBloggerNativePlayerUrl(
      Uri.parse('https://www.blogger.com/video.g?token=opaque-token')), isTrue);
    expect(BloggerVideoFeedClient.isBloggerNativePlayerUrl(
      Uri.parse('https://www.youtube.com/embed/abcdefghijk')), isFalse);
    expect(BloggerVideoFeedClient.isDirectBloggerUrl(
      Uri.parse('https://attacker.example/clip.mp4')), isFalse);
  });
}

class _FakeBloggerVideoApi implements BloggerVideoSocialApi {
  _FakeBloggerVideoApi({
    this.feed = const {'feed': {'entry': []}},
    this.playback = const {},
  });

  final Map<String, dynamic> feed;
  final Map<String, dynamic> playback;
  int? lastMaxResults;
  int? lastStartIndex;
  String? resolvedPostKey;

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) async {
    lastMaxResults = maxResults;
    lastStartIndex = startIndex;
    return feed;
  }

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) async {
    resolvedPostKey = postKey;
    return playback;
  }

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) async =>
      {'reactions': {}, 'comments': {}, 'reposts': {}};

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) async => {};

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) async => {};

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) async => {'comments': []};

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) async => {};
}

class _FakeFederatedBloggerVideoApi extends _FakeBloggerVideoApi
    implements FederatedVideoSocialApi {
  _FakeFederatedBloggerVideoApi({
    super.feed,
    this.discovery = const {'posts': [], 'hasMore': false, 'nextOffset': 0},
  });

  final Map<String, dynamic> discovery;
  int? lastFederatedLimit;
  int? lastFederatedOffset;

  @override
  Future<Map<String, dynamic>> getFederatedDiscovery({int limit = 60, int offset = 0}) async {
    lastFederatedLimit = limit;
    lastFederatedOffset = offset;
    return discovery;
  }

  @override
  Future<Map<String, dynamic>> setFederatedInteraction({
    required String objectId,
    required String type,
    required bool active,
  }) async => {'active': active};

  @override
  Future<Map<String, dynamic>> setFederatedFollow({
    required String actorUrl,
    required bool following,
  }) async => {'following': following};

  @override
  Future<Map<String, dynamic>> replyToFederatedPost({
    required String objectId,
    required String content,
  }) async => {'published': true};
}

