import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/feed/feed_screen.dart';
import 'package:testagram/features/feed/prepublication_review_store.dart';


class _MemoryPrepublicationReviewStore implements PrepublicationReviewStore {
  final List<PrepublicationReviewRecord> records = [];

  @override
  Future<List<PrepublicationReviewRecord>> read() async => List.of(records);

  @override
  Future<void> save(PrepublicationReviewRecord record) async {
    records.removeWhere((item) => item.reviewId == record.reviewId);
    records.insert(0, record);
  }

  @override
  Future<void> replace(List<PrepublicationReviewRecord> updated) async {
    records
      ..clear()
      ..addAll(updated);
  }
}

void main() {
  testWidgets('pinned lists appear as Home shortcuts and request the selected list feed', (tester) async {
    final requestedUris = <Uri>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        requestedUris.add(request.url);
        if (request.url.path == '/api/social/lists') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'items': [
                {'id': '123e4567-e89b-42d3-a456-426614174000', 'name': 'Kenya builders', 'pinned': true},
                {'id': '223e4567-e89b-42d3-a456-426614174000', 'name': 'Unpinned list', 'pinned': false},
              ],
            },
          }), 200);
        }
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Kenya builders'), findsOneWidget);
    expect(find.text('Unpinned list'), findsNothing);
    await tester.tap(find.text('Kenya builders'));
    await tester.pumpAndSettle();

    expect(requestedUris.any((uri) =>
        uri.path == '/api/feed/home' &&
        uri.queryParameters['list_id'] == '123e4567-e89b-42d3-a456-426614174000'), isTrue);
    expect(tester.takeException(), isNull);
    api.close();
  });

  testWidgets('X-inspired feed tabs query Following and desktop topics come from real posts', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requestedUris = <Uri>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        requestedUris.add(request.url);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{
                'id': 'topic-post',
                'origin': 'local',
                'content': 'Building in public #KenyaTech #BuildInPublic',
                'created_at': '2026-11-14T09:00:00Z',
                'author': {'username': 'builder', 'display_name': 'Builder'},
              }],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        if (request.url.path == '/api/hashtags/trending') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'items': [
                {'tag': 'KenyaTech', 'posts_count': 8, 'reasons': ['accelerating']},
                {'tag': 'BuildInPublic', 'posts_count': 5, 'reasons': []},
              ],
              'ranking': 'algorithm_topic_ranker_v1',
              'window': '7d',
            },
          }), 200);
        }
        if (request.url.path == '/api/trends/words') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'items': [
                {'word': 'innovation', 'posts_count': 6, 'reasons': ['accelerating']},
              ],
              'ranking': 'algorithm_word_ranker_v1',
              'window': '7d',
            },
          }), 200);
        }
        if (request.url.path.endsWith('/interaction-summary')) {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'likes': 2, 'replies': 1, 'reposts': 0},
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();

    expect(find.text('For you'), findsOneWidget);
    expect(find.text('Following'), findsOneWidget);
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Media'), findsOneWidget);
    expect(find.text('Discover'), findsOneWidget);
    expect(find.text("What's happening?"), findsOneWidget);
    expect(find.text("What's happening"), findsOneWidget);
    expect(find.text('#KenyaTech'), findsOneWidget);
    expect(find.text('#BuildInPublic'), findsOneWidget);
    expect(find.text('innovation'), findsOneWidget);
    expect(find.text('TRENDING HASHTAGS'), findsOneWidget);
    expect(find.text('TRENDING WORDS'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Following'));
    await tester.pumpAndSettle();
    expect(requestedUris.any((uri) =>
        uri.queryParameters['following_only'] == 'true' &&
        uri.queryParameters['feed'] == 'following'), isTrue);
    expect(tester.takeException(), isNull);
    api.close();
  });

  testWidgets('main-feed composer exposes privacy and image attachment controls', (tester) async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async => http.Response(jsonEncode({
        'ok': true,
        'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
      }), 200)),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compose post'));
    await tester.pumpAndSettle();

    expect(find.text('Create a post'), findsOneWidget);
    expect(find.text('Everyone'), findsOneWidget);
    expect(find.text('Followers'), findsOneWidget);
    expect(find.text('Only me'), findsOneWidget);
    expect(find.text('Add photo (0/4)'), findsOneWidget);
    expect(find.text('Add video (0/1)'), findsOneWidget);
    expect(find.text('Publish'), findsOneWidget);
    api.close();
  });

  testWidgets('main feed renders all attached images in a post gallery', (tester) async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{
                'id': 'post-with-gallery',
                'origin': 'local',
                'content': 'A gallery post',
                'created_at': '2026-11-12T09:00:00Z',
                'media_urls': [
                  'https://blogger.googleusercontent.com/img/u1/one.webp',
                  'https://blogger.googleusercontent.com/img/u1/two.webp',
                ],
                'author': {'username': 'alice', 'display_name': 'Alice'},
              }],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        if (request.url.path.endsWith('/interaction-summary')) {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'likes': 0, 'replies': 0, 'reposts': 0},
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();

    expect(find.text('A gallery post'), findsOneWidget);
    final images = tester.widgetList<Image>(find.byWidgetPredicate((widget) => widget is Image && widget.image is NetworkImage)).toList();
    expect(images, hasLength(2));
    final firstProvider = images.first.image;
    expect(firstProvider, isA<NetworkImage>());
    final normalizedImage = firstProvider as NetworkImage;
    expect(
      normalizedImage.url,
      'https://blogger.googleusercontent.com/img/u1/one.webp',
    );
    expect(normalizedImage.headers?['Authorization'], isNull);
    api.close();
  });

  testWidgets('video posts open Shorts instead of being decoded as images', (tester) async {
    final requestedUris = <Uri>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        requestedUris.add(request.url);
        if (request.url.path == '/api/feed/home' &&
            request.url.queryParameters['video_only'] == 'true') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
          }), 200);
        }
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{
                'id': 'video-post-1',
                'origin': 'local',
                'content': 'A short video',
                'is_video': true,
                'created_at': '2026-11-15T09:00:00Z',
                'media_urls': ['https://blogger.googleusercontent.com/video/video.mp4'],
                'media_content_types': ['video/mp4'],
                'author': {'id': 'creator-id', 'username': 'creator', 'display_name': 'Creator'},
              }],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        if (request.url.path.endsWith('/interaction-summary')) {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'likes': 0, 'replies': 0, 'reposts': 0},
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Watch in Shorts'), findsOneWidget);
    expect(find.byWidgetPredicate((widget) => widget is Image && widget.image is NetworkImage), findsNothing);
    // The video URL is never sent to Image.network; tapping opens the native
    // Shorts route, whose platform player is exercised by device/integration tests.
    expect(requestedUris.any((uri) => uri.queryParameters['video_only'] == 'true'), isFalse);
    expect(tester.takeException(), isNull);
    api.close();
  });

  testWidgets('main-feed composer publishes through the canonical Backend route', (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
          }), 200);
        }
        if (request.url.path == '/api/social/posts') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'id': 'post-created-1'},
          }), 201);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compose post'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hello from Testagram #BuildInPublic');
    await tester.pumpAndSettle();
    final publishButton = find.widgetWithText(FilledButton, 'Publish');
    expect(publishButton, findsOneWidget);
    expect(tester.widget<FilledButton>(publishButton).onPressed, isNotNull);
    await tester.ensureVisible(publishButton);
    await tester.tap(publishButton);
    await tester.pumpAndSettle();
    expect(find.text('Create a post'), findsNothing);

    final createRequest = requests.firstWhere((request) => request.url.path == '/api/social/posts');
    expect(createRequest.method, 'POST');
    expect(createRequest.headers['authorization'], 'Bearer testagram-native-access-token');
    expect(createRequest.headers['idempotency-key'], isNotEmpty);
    expect(jsonDecode(createRequest.body), {
      'content': 'Hello from Testagram #BuildInPublic',
      'visibility': 'public',
    });
    expect(find.text('Your post was published.'), findsOneWidget);
    api.close();
  });

  testWidgets('main-feed composer explains that a 202 submission is awaiting moderation', (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
          }), 200);
        }
        if (request.url.path == '/api/social/posts') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'review_id': '550e8400-e29b-41d4-a716-446655440001',
              'status': 'pending',
              'publication': 'withheld_pending_review',
            },
          }), 202);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(
        api: api,
        onSignOut: () async {},
        reviewStore: _MemoryPrepublicationReviewStore(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compose post'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Awaiting moderation');
    await tester.pumpAndSettle();
    final publishButton = find.widgetWithText(FilledButton, 'Publish');
    await tester.ensureVisible(publishButton);
    await tester.tap(publishButton);
    await tester.pumpAndSettle();

    expect(find.text('Your post is awaiting moderation review.'), findsOneWidget);
    expect(requests.where((r) => r.url.path == '/api/social/posts').length, 1);
    expect(requests.where((r) => r.url.path == '/api/feed/home').length, 1);
    api.close();
  });

  testWidgets('main-feed composer publishes and reads the created post back', (tester) async {
    var created = false;
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'staging-shaped-native-access-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': created ? [{
                'id': 'post-read-back-1',
                'origin': 'local',
                'content': 'Read-back verified from the Backend',
                'created_at': '2026-11-14T12:00:00Z',
                'author': {'username': 'staging_member', 'display_name': 'Staging Member'},
              }] : [],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        if (request.url.path == '/api/social/posts') {
          created = true;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'id': 'post-read-back-1'},
          }), 201);
        }
        if (request.url.path.endsWith('/interaction-summary')) {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'likes': 0, 'replies': 0, 'reposts': 0},
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Compose post'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Read-back verified from the Backend');
    await tester.pumpAndSettle();
    final publishButton = find.widgetWithText(FilledButton, 'Publish');
    await tester.ensureVisible(publishButton);
    await tester.tap(publishButton);
    await tester.pumpAndSettle();

    expect(find.text('Your post was published.'), findsOneWidget);
    expect(find.text('Read-back verified from the Backend'), findsOneWidget);
    expect(requests.where((r) => r.url.path == '/api/social/posts').length, 1);
    expect(requests.where((r) => r.url.path == '/api/feed/home').length, greaterThanOrEqualTo(2));
    expect(requests.firstWhere((r) => r.url.path == '/api/social/posts').headers['authorization'],
        'Bearer staging-shaped-native-access-token');
    api.close();
  });

  testWidgets('post menu publishes a quote through the canonical repost endpoint', (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{
                'id': 'quote-source-1',
                'canonical_url': 'https://alice.example.com/original-post.html',
                'origin': 'local',
                'content': 'Original post to quote',
                'created_at': '2026-11-14T09:00:00Z',
                'author': {'username': 'alice', 'display_name': 'Alice'},
              }],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'ok': true,
            'blogs': [{
              'blog_id': '123456789012345',
              'name': 'Alice on Blogger',
              'url': 'https://alice.example.com/',
              'role': 'ADMIN',
            }],
          }), 200);
        }
        if (request.url.path == '/api/feed/engagement') {
          return http.Response(jsonEncode({
            'reactions': {'quote-source-1': {'count': 0, 'liked': false}},
            'reposts': {'quote-source-1': {'count': 1, 'reposted': true}},
            'quotes': {'quote-source-1': {'count': 1}},
          }), 200);
        }
        if (request.url.path == '/api/bookmarks') {
          return http.Response(jsonEncode({'bookmarks': []}), 200);
        }
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'id': 'quote-1',
            'url': 'https://alice.example.com/2026/12/quote.html',
            'publishStatus': 'succeeded',
          }), 201);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Post actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quote post'));
    await tester.pumpAndSettle();

    expect(find.text('Original post to quote'), findsAtLeastNWidgets(1));
    await tester.enterText(find.byType(TextField).last, 'Adding my perspective');
    await tester.pumpAndSettle();
    final publish = find.widgetWithText(FilledButton, 'Publish quote');
    expect(tester.widget<FilledButton>(publish).onPressed, isNotNull);
    await tester.tap(publish);
    await tester.pumpAndSettle();

    final quoteRequest = requests.firstWhere(
      (request) => request.url.path == '/api/posts',
    );
    expect(quoteRequest.method, 'POST');
    final quotePayload = jsonDecode(quoteRequest.body) as Map<String, dynamic>;
    expect(quotePayload['blogId'], '123456789012345');
    expect(quotePayload['content'], 'Adding my perspective');
    expect(quotePayload['quoteOf'], 'https://alice.example.com/original-post.html');
    expect(quotePayload['quoteOfTitle'], 'Original post to quote');
    expect(quotePayload['quoteOfAuthor'], 'Alice');
    expect(quotePayload['draft'], isFalse);
    expect(quoteRequest.headers.entries.any((entry) => entry.key.toLowerCase() == 'idempotency-key' && entry.value.isNotEmpty), isTrue);
    expect(find.text('Your quote was published to Alice on Blogger.'), findsOneWidget);
    api.close();
  });

  testWidgets('remote Bluesky cards show provenance and hide unsupported interactions', (tester) async {
    final requestedPaths = <String>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        requestedPaths.add(request.url.path);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{
                'id': 'at://did:plc:example/app.bsky.feed.post/1',
                'content': 'A public Bluesky post',
                'origin': 'atproto',
                'created_at': '2026-11-16T09:00:00Z',
                'author': {
                  'id': 'did:plc:example',
                  'username': 'alice.bsky.social',
                  'display_name': 'Alice',
                  'protected_account': false,
                },
                // A stale or prematurely optimistic flag must not enable
                // local UUID-backed mutations for a protocol-native object.
                'capabilities': {
                  'like': true,
                  'reply': true,
                  'repost': true,
                  'quote': true,
                  'follow_author': true,
                },
              }],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        return http.Response(jsonEncode({'ok': true, 'data': {}}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();

    expect(requestedPaths.where((path) => path.endsWith('/interaction-summary')), isEmpty);
    expect(find.text('via Bluesky'), findsOneWidget);
    expect(find.text('A public Bluesky post'), findsOneWidget);
    expect(find.byIcon(Icons.mode_comment_outlined), findsNothing);
    expect(find.byIcon(Icons.repeat_rounded), findsNothing);
    expect(find.byIcon(Icons.favorite_border_rounded), findsNothing);
    expect(find.byIcon(Icons.bookmark_border_rounded), findsNothing);

    final menuFinder = find.ancestor(
      of: find.byTooltip('Post actions'),
      matching: find.byType(PopupMenuButton<String>),
    );
    expect(menuFinder, findsOneWidget);
    final menu = tester.widget<PopupMenuButton<String>>(menuFinder);
    final menuContext = tester.element(menuFinder);
    final entries = menu.itemBuilder(menuContext);
    final quote = entries.whereType<PopupMenuItem<String>>()
        .firstWhere((entry) => entry.value == 'quote');
    expect(quote.enabled, isFalse);

    // A protocol-native AT URI is not a local UUID. Opening the card must not
    // dispatch it to the local post-detail endpoint.
    await tester.tap(find.text('A public Bluesky post'));
    await tester.pumpAndSettle();
    expect(find.text('Remote post'), findsOneWidget);
    expect(find.textContaining('This remote object is not an ActivityPub post'), findsOneWidget);
    expect(
      requestedPaths.where((path) => path.contains('/api/social/posts/')),
      isEmpty,
    );
    api.close();
  });


  testWidgets('Bluesky feed cards stay read-only and never call local interaction APIs',
      (tester) async {
    final requestedPaths = <String>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requestedPaths.add(request.url.path);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{
                'id': 'at://did:plc:example/app.bsky.feed.post/record-1',
                'origin': 'atproto',
                'visibility': 'public',
                'content': 'A remote post from Bluesky',
                'created_at': '2026-11-22T03:00:00Z',
                'author': {'username': 'alice.bsky.social', 'display_name': 'Alice'},
              }],
              'has_more': false,
              'next_cursor': '',
            },
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(api: api, onSignOut: () async {}),
    ));
    await tester.pumpAndSettle();

    expect(find.text('A remote post from Bluesky'), findsOneWidget);
    expect(find.byIcon(Icons.mode_comment_outlined), findsNothing);
    expect(find.byIcon(Icons.repeat_rounded), findsNothing);
    expect(find.byIcon(Icons.favorite_border_rounded), findsNothing);
    expect(find.byIcon(Icons.bookmark_border_rounded), findsNothing);
    expect(requestedPaths.where((path) => path.endsWith('/interaction-summary')), isEmpty);

    await tester.tap(find.byTooltip('Post actions'));
    await tester.pumpAndSettle();
    final quoteItem = tester.widget<PopupMenuItem<String>>(
      find.byWidgetPredicate(
        (widget) => widget is PopupMenuItem<String> && widget.value == 'quote',
      ),
    );
    expect(quoteItem.enabled, isFalse);
    expect(
      requestedPaths.where((path) => path.startsWith('/api/social/posts/')),
      isEmpty,
    );

    // Use the explicit menu action so the popup is dismissed by its own
    // route action rather than trying to tap through the open menu overlay.
    await tester.tap(find.text('Open post'));
    await tester.pumpAndSettle();
    expect(find.text('Remote post'), findsOneWidget);
    expect(find.textContaining('This remote object is not an ActivityPub post'), findsOneWidget);
    expect(
      requestedPaths.where((path) => path.startsWith('/api/social/posts/')),
      isEmpty,
    );
    api.close();
  });


  testWidgets('persisted moderation review refreshes from Backend and records approval', (tester) async {
    const reviewId = '550e8400-e29b-41d4-a716-446655440001';
    final store = _MemoryPrepublicationReviewStore()
      ..records.add(PrepublicationReviewRecord(
        reviewId: reviewId,
        status: 'pending',
        submittedAt: DateTime.utc(2026, 12, 2, 10),
      ));
    final requestedPaths = <String>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((request) async {
        requestedPaths.add(request.url.path);
        if (request.url.path == '/api/feed/home') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
          }), 200);
        }
        if (request.url.path == '/api/social/moderation/reviews/$reviewId') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'id': reviewId,
              'status': 'approved',
              'post_id': '550e8400-e29b-41d4-a716-446655440003',
              'visibility': 'followers',
              'created_at': '2026-12-02T10:00:00Z',
              'updated_at': '2026-12-02T10:05:00Z',
            },
          }), 200);
        }
        return http.Response(jsonEncode({'ok': false}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: FeedScreen(
        api: api,
        onSignOut: () async {},
        reviewStore: store,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Awaiting moderation review'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Refresh'));
    await tester.pumpAndSettle();

    expect(
      requestedPaths.where((path) => path == '/api/social/moderation/reviews/$reviewId').length,
      1,
    );
    expect(find.text('Approved and published'), findsOneWidget);
    expect(find.text('Add media'), findsOneWidget);
    expect(store.records.single.status, 'approved');
    expect(store.records.single.postId, '550e8400-e29b-41d4-a716-446655440003');
    expect(store.records.single.visibility, 'followers');
    api.close();
  });


}
