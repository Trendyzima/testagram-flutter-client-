import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('reads and creates recursively nested social conversation replies', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-thread-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(jsonEncode({
            'replies': [
              {'id': 'reply-1', 'body': 'A nested reply', 'parent_reply_id': null},
            ],
            'hasMore': true,
            'nextCursor': {'createdAt': '2026-12-20 10:00:00', 'id': 'reply-1'},
          }), 200);
        }
        return http.Response(jsonEncode({
          'reply': {
            'id': 'reply-2',
            'body': 'Reply to reply',
            'parent_reply_id': 'reply-1',
          },
          'created': true,
        }), 201);
      }),
    );

    final page = await api.listCommentReplies(
      parentReplyId: 'reply-parent',
      limit: 25,
      beforeCreatedAt: '2026-12-20 10:00:00',
      beforeId: 'reply-before',
    );
    final data = page['data'] as Map;
    expect((data['replies'] as List).first['body'], 'A nested reply');
    expect(data['hasMore'], isTrue);
    expect(requests.first.url.path, '/api/comment-replies');
    expect(requests.first.url.queryParameters, {
      'parentReplyId': 'reply-parent',
      'limit': '25',
      'beforeCreatedAt': '2026-12-20 10:00:00',
      'beforeId': 'reply-before',
    });

    await api.createCommentReply(
      parentReplyId: 'reply-1',
      body: '  Reply to reply  ',
      mediaAssetIds: const ['med_abcdefghijkl'],
    );
    expect(requests.last.method, 'POST');
    expect(requests.last.url.path, '/api/comment-replies');
    expect(jsonDecode(requests.last.body), {
      'parentReplyId': 'reply-1',
      'body': 'Reply to reply',
      'mediaAssetIds': ['med_abcdefghijkl'],
    });
    expect(requests.last.headers['authorization'], 'Bearer native-thread-token');
    api.close();
  });

  test('rejects invalid recursive reply parent and media combinations locally', () async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-thread-token',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    await expectLater(
      api.listCommentReplies(),
      throwsArgumentError,
    );
    await expectLater(
      api.createCommentReply(body: 'Missing parent'),
      throwsArgumentError,
    );
    await expectLater(
      api.createCommentReply(parentCommentId: 'c1', parentReplyId: 'r1', body: 'Ambiguous'),
      throwsArgumentError,
    );
    await expectLater(
      api.createCommentReply(parentCommentId: 'c1', body: 'Duplicate media', mediaAssetIds: const ['med_abcdefghijkl', 'med_abcdefghijkl']),
      throwsArgumentError,
    );
    api.close();
  });

  test('loads bookmarked posts from the authenticated saved timeline', () async {
    late http.Request captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-bookmark-token',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'data': {'posts': [], 'next_cursor': 'next-page', 'has_more': true},
        }), 200);
      }),
    );

    await api.getBookmarkedPosts(limit: 25, cursor: 'bookmark-cursor');

    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/social/bookmarks');
    expect(captured.url.queryParameters, {
      'limit': '25',
      'before': 'bookmark-cursor',
    });
    expect(captured.headers['authorization'], 'Bearer native-bookmark-token');
    api.close();
  });

  test('search sends advanced filters through the native authenticated API', () async {
    late http.Request captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-search-token',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'data': {'posts': [], 'users': [], 'next_cursor': null},
        }), 200);
      }),
    );

    await api.search(
      query: 'solar energy',
      kind: 'posts',
      limit: 35,
      from: '@KenyaEnergy',
      since: '2026-11-01',
      until: '2026-11-23',
      language: 'EN-KE',
      sort: 'popular',
      mediaOnly: true,
      videoOnly: true,
    );

    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/search');
    expect(captured.url.queryParameters, {
      'q': 'solar energy',
      'kind': 'posts',
      'limit': '35',
      'from': 'KenyaEnergy',
      'since': '2026-11-01',
      'until': '2026-11-23',
      'language': 'en-ke',
      'sort': 'popular',
      'media_only': 'true',
      'video_only': 'true',
    });
    expect(captured.headers['authorization'], 'Bearer native-search-token');
    api.close();
  });

  group('BackendApi', () {
    test('loads a List-backed custom feed with an authenticated, scoped cursor', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-testagram-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [],
              'next_cursor': '',
              'has_more': false,
              'ranking_mode': 'chronological',
              'feed_mode': 'for_you',
              'list_id': '550e8400-e29b-41d4-a716-446655440000',
            },
          }), 200);
        }),
      );

      await api.getHomeFeed(
        limit: 17,
        cursor: 'scoped-cursor',
        feed: 'for_you',
        listId: '550E8400-E29B-41D4-A716-446655440000',
      );

      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/feed/home');
      expect(captured.url.queryParameters, {
        'limit': '17',
        'before': 'scoped-cursor',
        'feed': 'for_you',
        'list_id': '550e8400-e29b-41d4-a716-446655440000',
      });
      expect(captured.headers['authorization'], 'Bearer native-testagram-token');
      api.close();
    });

    test('rejects malformed custom feed List IDs before network access', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      await expectLater(api.getHomeFeed(listId: 'not-a-uuid'), throwsArgumentError);
      api.close();
    });

    test('creates, lists and removes remote author subscriptions through native Backend auth', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-testagram-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'verification_status': 'pending', 'subscriptions': []},
          }), request.method == 'POST' ? 202 : 200);
        }),
      );

      await api.subscribeRemoteAuthor(
        protocol: 'activitypub',
        identity: 'https://mastodon.example/users/alice',
      );
      await api.subscribeRemoteAuthor(
        protocol: 'bluesky',
        identity: 'did:plc:222222222222222222222222',
        handle: 'alice.bsky.social',
      );
      await api.listRemoteAuthorSubscriptions();
      await api.unsubscribeRemoteAuthor('123e4567-e89b-42d3-a456-426614174000');

      expect(requests, hasLength(4));
      expect(requests[0].method, 'POST');
      expect(requests[0].url.path, '/api/federation/subscriptions');
      expect(jsonDecode(requests[0].body), {
        'protocol': 'activitypub',
        'identity': 'https://mastodon.example/users/alice',
      });
      expect(requests[1].method, 'POST');
      expect(jsonDecode(requests[1].body), {
        'protocol': 'bluesky',
        'identity': 'did:plc:222222222222222222222222',
        'handle': 'alice.bsky.social',
      });
      expect(requests[2].method, 'GET');
      expect(requests[2].url.path, '/api/federation/subscriptions');
      expect(requests[3].method, 'DELETE');
      expect(requests[3].url.path,
          '/api/federation/subscriptions/123e4567-e89b-42d3-a456-426614174000');
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer native-testagram-token'), isTrue);
      api.close();
    });

    test('rejects malformed remote identities and subscription IDs before network access', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.subscribeRemoteAuthor(
        protocol: 'activitypub',
        identity: 'http://mastodon.example/users/alice',
      ), throwsArgumentError);
      expect(() => api.subscribeRemoteAuthor(
        protocol: 'bluesky',
        identity: 'alice.bsky.social',
      ), throwsArgumentError);
      expect(() => api.subscribeRemoteAuthor(
        protocol: 'unknown',
        identity: 'https://mastodon.example/users/alice',
      ), throwsArgumentError);
      expect(() => api.unsubscribeRemoteAuthor('not-a-uuid'), throwsArgumentError);
      api.close();
    });

    test('loads trending hashtags and a cursor-paginated hashtag timeline', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'items': [], 'posts': [], 'has_more': false},
          }), 200);
        }),
      );

      await api.getTrendingHashtags(limit: 12);
      await api.getHashtagTimeline('#Testagram', limit: 15, cursor: 'next-page');

      expect(requests, hasLength(2));
      expect(requests[0].method, 'GET');
      expect(requests[0].url.path, '/api/hashtags/trending');
      expect(requests[0].url.queryParameters, {'limit': '12'});
      expect(requests[1].method, 'GET');
      expect(requests[1].url.path, '/api/hashtags/Testagram');
      expect(requests[1].url.queryParameters, {
        'limit': '15',
        'before': 'next-page',
      });
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer testagram-native-access-token'), isTrue);
      api.close();
    });

    test('rejects invalid hashtag values and limits before sending', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.getTrendingHashtags(limit: 51), throwsArgumentError);
      expect(() => api.getHashtagTimeline('bad tag'), throwsArgumentError);
      expect(() => api.getHashtagTimeline(''), throwsArgumentError);
      expect(() => api.getHashtagTimeline('test', limit: 0), throwsArgumentError);
      api.close();
    });

    test('follows and unfollows normalized hashtags with authenticated requests', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'tag': 'testagram', 'is_following': request.method == 'POST'},
          }), 200);
        }),
      );

      await api.followHashtag('#Testagram');
      await api.unfollowHashtag('Testagram');

      expect(requests, hasLength(2));
      expect(requests[0].method, 'POST');
      expect(requests[0].url.path, '/api/hashtags/Testagram/follow');
      expect(jsonDecode(requests[0].body), isEmpty);
      expect(requests[1].method, 'DELETE');
      expect(requests[1].url.path, '/api/hashtags/Testagram/follow');
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer testagram-native-access-token'), isTrue);
      api.close();
    });

    test('rejects malformed hashtags before follow requests are sent', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.followHashtag('bad tag'), throwsArgumentError);
      expect(() => api.unfollowHashtag(''), throwsArgumentError);
      expect(() => api.followHashtag(List.filled(65, 'a').join()), throwsArgumentError);
      api.close();
    });

    test('publishes a canonical post with visibility and idempotency', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'id': 'post-123', 'visibility': 'public'},
          }), 201);
        }),
      );

      final response = await api.createPost(
        content: 'Hello Testagram #BuildInPublic',
        visibility: 'public',
        idempotencyKey: 'post-create-123456',
      );

      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/social/posts');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect(captured.headers['idempotency-key'], 'post-create-123456');
      expect(jsonDecode(captured.body), {
        'content': 'Hello Testagram #BuildInPublic',
        'visibility': 'public',
      });
      expect((response['data'] as Map)['id'], 'post-123');
      api.close();
    });

    test('preserves HTTP 202 for a post awaiting native moderation review', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          expect(request.url.path, '/api/social/posts');
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'review_id': '550e8400-e29b-41d4-a716-446655440001',
              'status': 'pending',
              'publication': 'withheld_pending_review',
            },
          }), 202);
        }),
      );

      final result = await api.createPostSubmission(
        content: 'Needs human review',
        visibility: 'public',
        idempotencyKey: 'post-review-123456',
      );

      expect(result.statusCode, 202);
      expect(result.awaitingReview, isTrue);
      expect((result.body['data'] as Map)['status'], 'pending');
      api.close();
    });

    test('reads only the caller-scoped pre-publication review status route', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'id': '550e8400-e29b-41d4-a716-446655440001', 'status': 'pending'},
          }), 200);
        }),
      );

      await api.getPrepublicationReviewStatus('550e8400-e29b-41d4-a716-446655440001');

      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/social/moderation/reviews/550e8400-e29b-41d4-a716-446655440001');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect(() => api.getPrepublicationReviewStatus('not-a-uuid'), throwsArgumentError);
      api.close();
    });

    test('rejects invalid post content, visibility and idempotency locally', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.createPost(content: '  ', idempotencyKey: 'post-create-123456'),
          throwsArgumentError);
      expect(() => api.createPost(content: 'Hello', visibility: 'world',
          idempotencyKey: 'post-create-123456'), throwsArgumentError);
      expect(() => api.createPost(content: 'Hello', idempotencyKey: 'short'),
          throwsArgumentError);
      api.close();
    });

    test('waits for Data Centre replication before returning a ready upload', () async {
      var completionAttempts = 0;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          if (request.method == 'POST' && request.url.path == '/api/media/upload-intent') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/0123456789abcdef0123456789abcdef',
                'url': '/api/media/upload?key=users%2Falice%2F0123456789abcdef0123456789abcdef',
              },
            }), 201);
          }
          if (request.method == 'PUT' && request.url.path == '/api/media/upload') {
            return http.Response('', 204);
          }
          if (request.method == 'POST' && request.url.path == '/api/media/complete') {
            completionAttempts++;
            if (completionAttempts == 1) {
              return http.Response(jsonEncode({
                'ok': true,
                'data': {
                  'key': 'users/alice/0123456789abcdef0123456789abcdef',
                  'status': 'replication_pending',
                  'retry_after_ms': 1000,
                },
              }), 202);
            }
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/0123456789abcdef0123456789abcdef',
                'status': 'ready',
                'visibility': 'public',
                'content_type': 'image/jpeg',
                'size_bytes': 3,
              },
            }), 201);
          }
          return http.Response('{}', 404);
        }),
      );

      final asset = await api.uploadPublicImage(
        name: 'photo.jpg',
        contentType: 'image/jpeg',
        bytes: [1, 2, 3],
      );

      expect(completionAttempts, 2);
      expect(asset['status'], 'ready');
      expect(asset['size_bytes'], 3);
      api.close();
    });

    test('uploads followers-only post media into private storage', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/media/upload-intent') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/0123456789abcdef0123456789abcdef',
                'url': '/api/media/upload?key=users%2Falice%2F0123456789abcdef0123456789abcdef',
              },
            }), 201);
          }
          if (request.method == 'PUT') return http.Response('', 204);
          if (request.url.path == '/api/media/complete') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/0123456789abcdef0123456789abcdef',
                'status': 'ready',
                'visibility': 'private',
              },
            }), 201);
          }
          return http.Response('unexpected request', 500);
        }),
      );

      final asset = await api.uploadPostImage(
        name: 'followers.jpg',
        contentType: 'image/jpeg',
        bytes: [1, 2, 3],
        visibility: 'followers',
      );

      expect(asset['visibility'], 'private');
      expect(jsonDecode(requests[0].body)['visibility'], 'private');
      expect(jsonDecode(requests[2].body)['visibility'], 'private');
      expect(requests.map((request) => request.method), ['POST', 'PUT', 'POST']);
      api.close();
    });

    test('attaches a verified media asset to an owned main-feed post', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'key': 'media/key-1', 'post_id': 'post-1'},
          }), 200);
        }),
      );

      await api.attachPostMedia('post-1', 'media/key-1');
      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/media/attach');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect(jsonDecode(captured.body), {'key': 'media/key-1', 'post_id': 'post-1'});
      api.close();
    });

    test('requests private CDN media access with an authenticated Backend call', () async {
      late http.Request captured;
      final expiry = DateTime.now().toUtc().add(const Duration(minutes: 2));
      const key = 'users/alice/0123456789abcdef0123456789abcdef';
      const assertion = 'Bearer v1.payload.signature';
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'url': 'https://media.testagram.site/v1/$key',
              'authorization': assertion,
              'expires_at': expiry.toIso8601String(),
              'expires_in_seconds': 120,
              'visibility': 'private',
            },
          }), 200);
        }),
      );

      final access = await api.getPrivateMediaAccess(key);
      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/media/cdn-download-url');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect(jsonDecode(captured.body), {'key': key});
      expect(access.url.toString(), 'https://media.testagram.site/v1/$key');
      expect(access.headers, {'Authorization': assertion});
      expect(access.expiresAt.isAfter(DateTime.now().toUtc()), isTrue);
      expect(access.url.hasQuery, isFalse);
      api.close();
    });

    test('accepts legacy external owner IDs with underscores and periods', () async {
      const key = 'users/user_123.test/0123456789abcdef0123456789abcdef';
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async => http.Response(jsonEncode({
          'ok': true,
          'data': {
            'url': 'https://media.testagram.site/v1/$key',
            'authorization': 'Bearer v1.payload.signature',
            'expires_at': DateTime.now().toUtc().add(const Duration(minutes: 2)).toIso8601String(),
            'expires_in_seconds': 120,
            'visibility': 'private',
          },
        }), 200)),
      );
      final access = await api.getPrivateMediaAccess(key);
      expect(access.headers['Authorization'], 'Bearer v1.payload.signature');
      api.close();
    });

    test('rejects malformed private media keys and unsafe CDN responses', () async {
      var calls = 0;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async {
          calls++;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'url': 'https://media.testagram.site/v1/users/alice/0123456789abcdef0123456789abcdef?token=leak',
              'authorization': 'Bearer v1.payload.signature',
              'expires_at': DateTime.now().toUtc().add(const Duration(minutes: 1)).toIso8601String(),
            },
          }), 200);
        }),
      );

      await expectLater(api.getPrivateMediaAccess('../private/object'), throwsArgumentError);
      await expectLater(
        api.getPrivateMediaAccess('users/alice/0123456789abcdef0123456789abcdef'),
        throwsA(isA<BackendApiException>()),
      );
      expect(calls, 1);
      api.close();
    });

    test('wallet methods use the authenticated native capability contract', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'ok': true, 'data': {'status': 'ok'}}), 200);
        }),
      );

      await api.getWalletBalance(currency: 'KES');
      await api.listWalletTransactions(limit: 25);
      await api.resolveWalletRecipient('@recipient_1');
      await api.transferWalletFunds(
        recipientId: '00000000-0000-4000-8000-000000000002',
        amount: '125.50',
        note: 'Thanks',
        idempotencyKey: 'wallet-transfer-key-001',
      );

      expect(requests, hasLength(4));
      expect(requests.every((request) => request.method == 'POST'), isTrue);
      expect(requests.every((request) => request.url.path == '/api/capability'), isTrue);
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer testagram-native-access-token'), isTrue);
      final payloads = requests.map((request) => jsonDecode(request.body) as Map).toList();
      expect(payloads[0], {'capability': 'testagram.wallet.balance', 'input': {'currency': 'KES'}});
      expect(payloads[1], {'capability': 'testagram.wallet.transactions.list', 'input': {'limit': 25}});
      expect(payloads[2], {'capability': 'testagram.wallet.recipient.resolve', 'input': {'username': 'recipient_1'}});
      expect(payloads[3], {
        'capability': 'testagram.wallet.transfer',
        'input': {
          'recipient_id': '00000000-0000-4000-8000-000000000002',
          'amount': '125.50',
          'note': 'Thanks',
          'idempotency_key': 'wallet-transfer-key-001',
        },
      });
      api.close();
    });

    test('wallet API validates limits, recipient and idempotency locally', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.listWalletTransactions(limit: 101), throwsArgumentError);
      expect(() => api.resolveWalletRecipient('@'), throwsArgumentError);
      expect(() => api.transferWalletFunds(
        recipientId: 'recipient', amount: '10', idempotencyKey: 'short',
      ), throwsArgumentError);
      api.close();
    });

    test('loads the canonical post feed using a Testagram native access token', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'posts': [{'id': 'post-1', 'content': 'Hello Testagram'}],
              'next_cursor': 'cursor-2',
              'has_more': true,
            },
            'error': null,
          }), 200);
        }),
      );

      final response = await api.getHomeFeed(limit: 20, followingOnly: true);
      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/feed/home');
      expect(captured.url.queryParameters['following_only'], 'true');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect((response['data'] as Map)['posts'], hasLength(1));
      api.close();
    });

    test('lists post interactions through the authenticated Backend route', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'items': [], 'has_more': false},
          }), 200);
        }),
      );

      await api.listPostInteractions(
        '00000000-0000-4000-8000-000000000001',
        kind: 'likes',
      );
      expect(captured.method, 'GET');
      expect(captured.url.path,
          '/api/post-interactions');
      expect(captured.url.queryParameters['limit'], '100');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      api.close();
    });

    test('rejects unsupported interaction kinds and page limits locally', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(
        () => api.listPostInteractions('post-id', kind: 'quote-likes'),
        throwsArgumentError,
      );
      expect(
        () => api.listPostInteractions('post-id', kind: 'likes', limit: 101),
        throwsArgumentError,
      );
      api.close();
    });

    test('loads privacy-filtered profile posts through Main member timeline', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'posts': [{'id': 'post-1', 'html': 'Profile post', 'image': '', 'video': ''}],
            'hasMore': true,
          }), 200);
        }),
      );
      final response = await api.getProfilePosts(
        '00000000-0000-4000-8000-000000000002',
        cursor: '20',
      );
      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/members/posts');
      expect(captured.url.queryParameters, {
        'userId': '00000000-0000-4000-8000-000000000002',
        'limit': '20',
        'offset': '20',
      });
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect((response['data'] as Map)['posts'], hasLength(1));
      expect((response['data'] as Map)['next_cursor'], '21');
      api.close();
    });

    test('lists profile followers from Main privacy-filtered connections', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'members': List.generate(30, (index) => {
              'id': 'member-$index',
              'username': 'member_$index',
              'display_name': 'Member $index',
            }),
            'hasMore': true,
            'limit': 30,
            'offset': 0,
          }), 200);
        }),
      );
      final response = await api.listProfileConnections(
        '00000000-0000-4000-8000-000000000002',
        kind: 'followers',
      );
      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/followers');
      expect(captured.url.queryParameters, {
        'userId': '00000000-0000-4000-8000-000000000002',
        'limit': '30',
        'offset': '0',
      });
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect((response['data'] as Map)['items'], hasLength(30));
      expect((response['data'] as Map)['next_cursor'], '30');
      expect((response['data'] as Map)['has_more'], isTrue);
      api.close();
    });

    test('resolves the current native session through Main member APIs', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'verified-native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/me') {
            return http.Response(jsonEncode({
              'user': {
                'id': '00000000-0000-4000-8000-000000000002',
                'displayName': 'Linked Member',
                'avatarUrl': 'https://google.example/provider-avatar.png',
              },
            }), 200);
          }
          if (request.url.path == '/api/members') {
            return http.Response(jsonEncode({
              'member': {
                'id': '00000000-0000-4000-8000-000000000002',
                'username': 'linked_member',
                'display_name': 'Linked Member',
                'avatar_url': 'https://blogger.googleusercontent.com/custom-avatar.png',
                'is_private': 0,
                'is_following': 0,
              },
            }), 200);
          }
          if (request.url.path == '/api/profile/links') {
            return http.Response(jsonEncode({'links': []}), 200);
          }
          return http.Response('{}', 404);
        }),
      );

      final profile = await api.getMyProfile();
      expect(requests.map((request) => request.url.path),
          containsAll(['/api/me', '/api/members', '/api/profile/links']));
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer verified-native-access-token'), isTrue);
      expect((profile['data'] as Map)['username'], 'linked_member');
      expect((profile['data'] as Map)['is_self'], isTrue);
      expect((profile['data'] as Map)['avatar_url'],
          'https://blogger.googleusercontent.com/custom-avatar.png');
      api.close();
    });

    test('loads a profile through Main member lookup', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/members') {
            return http.Response(jsonEncode({
              'member': {
                'id': '00000000-0000-4000-8000-000000000002',
                'username': 'test_user',
                'avatar_url': 'https://media.testagram.site/avatar.png',
                'is_private': 1,
                'is_following': 0,
                'followers': 0,
                'following': 0,
              },
            }), 200);
          }
          if (request.url.path == '/api/profile/links') {
            return http.Response(jsonEncode({'links': []}), 403);
          }
          return http.Response('{}', 404);
        }),
      );

      final response = await api.getProfile('00000000-0000-4000-8000-000000000002');
      expect(requests.first.method, 'GET');
      expect(requests.first.url.path, '/api/members');
      expect(requests.first.url.queryParameters['userId'],
          '00000000-0000-4000-8000-000000000002');
      expect(requests.first.headers['authorization'], 'Bearer testagram-native-access-token');
      expect((response['data'] as Map)['can_view_posts'], isFalse);
      api.close();
    });

    test('loads a privacy-filtered post detail using a native access token', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'post': {
              'id': '00000000-0000-4000-8000-000000000001',
              'content': 'A privacy-filtered post',
              'likes_count': 3,
              'image_url': '',
              'profiles': {},
            },
          }), 200);
        }),
      );

      final response = await api.getPost('00000000-0000-4000-8000-000000000001');
      expect(captured.method, 'GET');
      expect(captured.url.path,
          '/api/posts');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect((response['data'] as Map)['content'], 'A privacy-filtered post');
      api.close();
    });

    test('sends reactions only through the authenticated social API', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'is_liked': true}}), 200);
        }),
      );

      await api.reactToPost('00000000-0000-4000-8000-000000000001');
      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/reactions');
      expect(jsonDecode(captured.body), {'emoji': '❤️'});
      expect(captured.headers['authorization'], 'Bearer jwt');
      api.close();
    });

    test('creates replies through the canonical social API', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'id': 'reply-1'}}), 201);
        }),
      );

      await api.createPostReply('post-id', 'A reply');
      expect(captured.url.path, '/api/comments');
      expect(jsonDecode(captured.body), {'content': 'A reply'});
      api.close();
    });

    test('searches people and posts through the Backend search route', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'users': [], 'posts': []}}), 200);
        }),
      );
      await api.search(query: 'testagram', kind: 'all');
      expect(captured.url.path, '/api/search');
      expect(captured.url.queryParameters['q'], 'testagram');
      expect(captured.url.queryParameters['kind'], 'all');
      api.close();
    });

    test('creates threads through the dedicated threads endpoint', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'id': 'thread-1'}}), 201);
        }),
      );
      await api.createThread('A separate thread');
      expect(captured.url.path, '/api/threads');
      expect(jsonDecode(captured.body), {'body': 'A separate thread', 'visibility': 'public'});
      api.close();
    });

    test('lists public polls using bounded offset pagination', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'items': [], 'next_offset': 20, 'has_more': true},
          }), 200);
        }),
      );

      await api.listPolls(limit: 20, offset: 20);
      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/social/polls');
      expect(captured.url.queryParameters, {'limit': '20', 'offset': '20'});
      expect(captured.headers['authorization'], 'Bearer jwt');
      api.close();
    });

    test('creates polls using the validated Backend payload', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'id': 'poll-1'}}), 201);
        }),
      );

      await api.createPoll(
        question: 'Which feature next?',
        description: 'Choose one',
        options: ['Messages', 'Communities'],
      );
      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/social/polls');
      expect(jsonDecode(captured.body), {
        'question': 'Which feature next?',
        'description': 'Choose one',
        'options': ['Messages', 'Communities'],
      });
      api.close();
    });

    test('votes on a poll using the selected option UUID', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'voted': true}}), 200);
        }),
      );

      await api.votePoll(
        '00000000-0000-4000-8000-000000000001',
        '00000000-0000-4000-8000-000000000002',
      );
      expect(captured.method, 'POST');
      expect(captured.url.path,
          '/api/social/polls/00000000-0000-4000-8000-000000000001/vote');
      expect(jsonDecode(captured.body), {
        'option_id': '00000000-0000-4000-8000-000000000002',
      });
      api.close();
    });

    test('paginates notifications using the Backend cursor', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'items': [], 'next_cursor': ''}}), 200);
        }),
      );
      await api.listNotifications(limit: 30, cursor: 'opaque-cursor');
      expect(captured.url.path, '/api/social/notifications');
      expect(captured.url.queryParameters['limit'], '30');
      expect(captured.url.queryParameters['cursor'], 'opaque-cursor');
      api.close();
    });

    test('loads saved threads using the canonical thread tab and cursor', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'items': [], 'next_cursor': '', 'has_more': false}}), 200);
        }),
      );
      await api.getThreads(tab: 'saved', limit: 20, cursor: 'thread-cursor');
      expect(captured.url.path, '/api/threads');
      expect(captured.url.queryParameters['tab'], 'saved');
      expect(captured.url.queryParameters['cursor'], 'thread-cursor');
      expect(captured.headers['authorization'], 'Bearer jwt');
      api.close();
    });


    test('uploads an image through the bounded gateway and verifies its checksum', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/media/upload-intent') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {'key': 'media/key-1', 'url': '/api/media/upload?key=media%2Fkey-1'},
            }), 201);
          }
          if (request.method == 'PUT') return http.Response('', 204);
          if (request.url.path == '/api/media/complete') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {'key': 'media/key-1', 'status': 'ready', 'public_url': 'https://cdn.testagram.site/key-1'},
            }), 201);
          }
          return http.Response('unexpected request', 500);
        }),
      );

      final asset = await api.uploadPublicImage(
        name: 'photo.png',
        contentType: 'image/png',
        bytes: [1, 2, 3],
      );

      expect(asset['key'], 'media/key-1');
      expect(requests.map((request) => request.method), ['POST', 'PUT', 'POST']);
      expect(requests[0].url.path, '/api/media/upload-intent');
      expect(jsonDecode(requests[0].body), {
        'name': 'photo.png',
        'content_type': 'image/png',
        'visibility': 'public',
        'size_bytes': 3,
      });
      expect(requests[1].url.path, '/api/media/upload');
      expect(requests[1].headers['authorization'], 'Bearer jwt');
      expect(requests[1].headers['content-type'], 'image/png');
      expect(requests[1].bodyBytes, [1, 2, 3]);
      expect(jsonDecode(requests[2].body), {
        'key': 'media/key-1',
        'visibility': 'public',
        'content_type': 'image/png',
        'checksum_sha256': '039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81',
      });
      api.close();
    });

    test('uploads followers-only post media into the private namespace', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/media/upload-intent') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {'key': 'media/private-key-1', 'url': '/api/media/upload?key=media%2Fprivate-key-1'},
            }), 201);
          }
          if (request.method == 'PUT') return http.Response('', 204);
          if (request.url.path == '/api/media/complete') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {'key': 'media/private-key-1', 'status': 'ready'},
            }), 201);
          }
          return http.Response('unexpected request', 500);
        }),
      );

      final asset = await api.uploadPostImage(
        name: 'followers.png',
        contentType: 'image/png',
        bytes: [4, 5, 6],
        visibility: 'followers',
      );

      expect(asset['key'], 'media/private-key-1');
      expect(jsonDecode(requests[0].body)['visibility'], 'private');
      expect(jsonDecode(requests[2].body)['visibility'], 'private');
      expect(requests[2].url.path, '/api/media/complete');
      api.close();
    });

    test('attaches only a ready media key through the thread media endpoint', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({'ok': true, 'data': {'attached': true}}), 200);
        }),
      );

      await api.attachThreadMedia('thread-1', 'media/key-1');
      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/threads/thread-1/media');
      expect(jsonDecode(captured.body), {'key': 'media/key-1'});
      api.close();
    });

    test('rejects unsupported image types before creating an upload intent', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );

      await expectLater(
        api.uploadPublicImage(name: 'bad.svg', contentType: 'image/svg+xml', bytes: [1]),
        throwsA(isA<BackendApiException>()),
      );
      api.close();
    });

    test('normalizes backend request timeouts into a readable API error', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async {
          throw TimeoutException('test timeout');
        }),
      );

      await expectLater(
        api.getHomeFeed(),
        throwsA(isA<BackendApiException>().having(
          (error) => error.message,
          'message',
          'The request timed out. Check your connection and try again.',
        )),
      );
      api.close();
    });

    test('retries a safe GET once after the gateway wakes an idle machine', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (requests.length == 1) {
            return http.Response(
              jsonEncode({'ok': false, 'error': 'machine_waking_or_unavailable'}),
              503,
              headers: {
                'x-testagram-recovery': 'attempted',
                'retry-after': '0',
              },
            );
          }
          return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
        }),
      );

      final result = await api.getHomeFeed();

      expect(result['ok'], isTrue);
      expect(requests, hasLength(2));
      expect(requests.every((request) => request.method == 'GET'), isTrue);
      api.close();
    });

    test('does not replay a non-idempotent POST after machine recovery', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({'ok': false, 'error': 'machine_awake_retry_required'}),
            503,
            headers: {
              'x-testagram-recovery': 'attempted',
              'retry-after': '0',
            },
          );
        }),
      );

      await expectLater(
        api.createThread('do not duplicate'),
        throwsA(isA<BackendApiException>()
            .having((error) => error.statusCode, 'statusCode', 503)
            .having((error) => error.code, 'code', 'machine_awake_retry_required')),
      );
      expect(requests, hasLength(1));
      api.close();
    });

    test('replays a POST only when its endpoint supplies an idempotency key', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (requests.length == 1) {
            return http.Response(
              jsonEncode({'ok': false, 'error': 'machine_waking_or_unavailable'}),
              503,
              headers: {
                'x-testagram-recovery': 'attempted',
                'retry-after': '0',
              },
            );
          }
          return http.Response(jsonEncode({'ok': true, 'data': {'id': 'post-1'}}), 201);
        }),
      );

      final result = await api.createPost(
        content: 'wake-safe post',
        idempotencyKey: 'wake-safe-post-001',
      );

      expect(result['ok'], isTrue);
      expect(requests, hasLength(2));
      expect(requests[0].headers['idempotency-key'], 'wake-safe-post-001');
      expect(requests[1].headers['idempotency-key'], 'wake-safe-post-001');
      api.close();
    });

    test('retries safe reads through a bounded InstaBox cold-start window', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (requests.length <= 3) {
            return http.Response(
              jsonEncode({'ok': false, 'error': 'machine_waking_or_unavailable'}),
              503,
              headers: {
                'x-testagram-recovery': 'attempted',
                'retry-after': '0',
              },
            );
          }
          return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
        }),
      );

      final result = await api.getHomeFeed();
      expect(result['ok'], isTrue);
      expect(requests, hasLength(4));
      expect(requests.every((request) => request.method == 'GET'), isTrue);
      api.close();
    });

    test('applies bounded wake retries to list endpoints outside the main request helper', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (requests.length <= 3) {
            return http.Response(
              jsonEncode({'ok': false, 'error': 'machine_waking_or_unavailable'}),
              503,
              headers: {
                'x-testagram-recovery': 'attempted',
                'retry-after': '0',
              },
            );
          }
          return http.Response(jsonEncode([]), 200);
        }),
      );

      final result = await api.getVideoComments('00000000-0000-4000-8000-000000000001');
      expect(result, isEmpty);
      expect(requests, hasLength(4));
      expect(requests.every((request) => request.method == 'GET'), isTrue);
      api.close();
    });

    test('loads public creator channel details through the canonical Backend route', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => null,
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({
            'id': '00000000-0000-4000-8000-000000000001',
            'handle': 'creator',
            'name': 'Creator Channel',
            'subscriber_count': 12,
            'video_count': 1,
            'videos': [{'id': 'video-1', 'title': 'Public video'}],
          }), 200);
        }),
      );

      final result = await api.getPublicVideoChannel(
        '00000000-0000-4000-8000-000000000001',
      );
      expect(result['name'], 'Creator Channel');
      expect(result['subscriber_count'], 12);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path,
          '/api/video/channels/00000000-0000-4000-8000-000000000001');
      expect(requests.single.headers.containsKey('authorization'), isFalse);
      api.close();
    });

    test('loads channel subscriptions from the authenticated Backend route', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({
            'items': [
              {'channel_id': '00000000-0000-4000-8000-000000000001'},
              {'channel_id': 'malformed'},
            ],
          }), 200);
        }),
      );

      final result = await api.getCreatorVideoChannelSubscriptions();
      expect(result, ['00000000-0000-4000-8000-000000000001']);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/api/video/subscriptions');
      expect(requests.single.headers['authorization'], 'Bearer native-access-token');
      api.close();
    });

    test('subscribes to creator channels only through the authenticated Backend route', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'subscribed': true}), 200);
        }),
      );

      final result = await api.subscribeToCreatorVideoChannel(
        '00000000-0000-4000-8000-000000000001',
      );
      expect(result['subscribed'], isTrue);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.url.path,
          '/api/video/channels/00000000-0000-4000-8000-000000000001/subscribe');
      expect(requests.single.headers['authorization'], 'Bearer native-access-token');
      api.close();
    });

    test('unsubscribes from creator channels through the authenticated Backend route', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'subscribed': false}), 200);
        }),
      );

      final result = await api.unsubscribeFromCreatorVideoChannel(
        '00000000-0000-4000-8000-000000000001',
      );
      expect(result['subscribed'], isFalse);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'DELETE');
      expect(requests.single.url.path,
          '/api/video/channels/00000000-0000-4000-8000-000000000001/subscribe');
      expect(requests.single.headers['authorization'], 'Bearer native-access-token');
      api.close();
    });

    test('rejects malformed creator channel IDs before issuing a request', () async {
      var requestCount = 0;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-access-token',
        client: MockClient((request) async {
          requestCount++;
          return http.Response('{}', 200);
        }),
      );
      expect(
        () => api.subscribeToCreatorVideoChannel('../private'),
        throwsArgumentError,
      );
      expect(requestCount, 0);
      api.close();
    });

    test('applies bounded wake retries to the anonymous video feed', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => null,
        client: MockClient((request) async {
          requests.add(request);
          if (requests.length <= 2) {
            return http.Response('waking', 503, headers: {
              'x-testagram-recovery': 'attempted',
              'retry-after': '0',
            });
          }
          return http.Response(jsonEncode([]), 200);
        }),
      );

      final result = await api.getVideoFeed();
      expect(result, isEmpty);
      expect(requests, hasLength(3));
      expect(requests.every((request) => request.method == 'GET'), isTrue);
      api.close();
    });

    test('reports awake-ready for an unsafe write without replaying it', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'ok': false,
              'error': 'application_ready_retry_required',
              'message': 'Testagram is awake and ready.',
            }),
            503,
            headers: {
              'x-testagram-recovery': 'ready',
              'retry-after': '1',
            },
          );
        }),
      );

      await expectLater(
        api.callCapability(
          'testagram.wallet.transfer',
          input: {'recipient': 'user-123', 'amount_kes': 100},
        ),
        throwsA(isA<BackendApiException>()
            .having((error) => error.code, 'code', 'API_ORIGIN_RETRY_READY')
            .having((error) => error.statusCode, 'statusCode', 503)),
      );
      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      api.close();
    });

    test('does not wait through a long machine cooldown and exposes Retry-After', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({'ok': false, 'error': 'machine_wake_failed'}),
            503,
            headers: {
              'x-testagram-recovery': 'attempted',
              'retry-after': '120',
            },
          );
        }),
      );

      await expectLater(
        api.getHomeFeed(),
        throwsA(isA<BackendApiException>()
            .having((error) => error.statusCode, 'statusCode', 503)
            .having((error) => error.code, 'code', 'machine_wake_failed')
            .having((error) => error.retryAfter, 'retryAfter', const Duration(seconds: 120))
            .having((error) => error.message, 'message',
                'Testagram is temporarily unavailable. Please try again in 120 seconds.')),
      );
      expect(requests, hasLength(1));
      api.close();
    });

    test('surfaces structured Backend errors', () async {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response(
          jsonEncode({'error': {'code': 'IDENTITY_APPROVAL_REQUIRED', 'message': 'Identity review is required'}}),
          403,
        )),
      );
      await expectLater(
        api.getHomeFeed(),
        throwsA(isA<BackendApiException>()
            .having((e) => e.statusCode, 'statusCode', 403)
            .having((e) => e.code, 'code', 'IDENTITY_APPROVAL_REQUIRED')
            .having((e) => e.message, 'message', 'Identity review is required')),
      );
      api.close();
    });
    test('calls native Backend capabilities with the Testagram session', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({'user_id': 'account-1', 'username': 'recipient'}),
            200,
          );
        }),
      );

      final response = await api.callCapability(
        'testagram.wallet.recipient.resolve',
        input: {'username': 'recipient'},
      );

      expect(captured.method, 'POST');
      expect(captured.url.path, '/api/capability');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect(jsonDecode(captured.body), {
        'capability': 'testagram.wallet.recipient.resolve',
        'input': {'username': 'recipient'},
      });
      expect(response['user_id'], 'account-1');
      api.close();
    });

    test('loads a single poll through the authenticated Backend route', () async {
      late http.Request captured;
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'id': '00000000-0000-4000-8000-000000000001',
              'question': 'Which feature next?',
              'options': [],
              'has_voted': false,
            },
          }), 200);
        }),
      );

      final response = await api.getPoll('00000000-0000-4000-8000-000000000001');
      expect(captured.method, 'GET');
      expect(captured.url.path, '/api/social/polls/00000000-0000-4000-8000-000000000001');
      expect(captured.headers['authorization'], 'Bearer testagram-native-access-token');
      expect((response['data'] as Map)['question'], 'Which feature next?');
      api.close();
    });

    test('toggles thread likes, reposts and bookmarks through authenticated routes', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'testagram-native-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({
            'ok': true,
            'data': {'thread_id': '00000000-0000-4000-8000-000000000001'},
          }), 200);
        }),
      );

      const threadId = '00000000-0000-4000-8000-000000000001';
      await api.toggleThreadLike(threadId);
      await api.toggleThreadRepost(threadId);
      await api.toggleThreadBookmark(threadId);

      expect(requests, hasLength(3));
      expect(requests.map((request) => request.method), everyElement('POST'));
      expect(requests.map((request) => request.url.path), [
        '/api/threads/$threadId/likes/toggle',
        '/api/threads/$threadId/reposts/toggle',
        '/api/threads/$threadId/bookmarks/toggle',
      ]);
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer testagram-native-access-token'), isTrue);
      expect(requests.every((request) => request.body == '{}'), isTrue);
      expect(requests.every((request) => request.headers['content-type'] == 'application/json'), isTrue);
      api.close();
    });
  });

  test('maps Audio Spaces and follow-request actions to Backend-owned capabilities', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-route-contract-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
      }),
    );

    await api.listLiveAudioSpaces();
    await api.getAudioSpace('space-uuid');
    await api.getMyAudioSpaceStatus('space-uuid');
    await api.createAudioSpace(title: 'Kenya builders', description: 'Live discussion', maxAudience: 250);
    await api.joinAudioSpace('space-uuid');
    await api.requestAudioSpaceSpeaker('space-uuid');
    await api.listAudioSpaceSpeakerRequests('space-uuid');
    await api.decideAudioSpaceSpeaker(spaceId: 'space-uuid', userId: 'speaker-uuid', approve: true);
    await api.leaveAudioSpace('space-uuid');
    await api.updateAudioSpace(spaceId: 'space-uuid', title: 'Updated title', description: 'Updated description');
    await api.sendAudioSpaceSuperchat(spaceId: 'space-uuid', message: 'Great session', amount: '100', idempotencyKey: 'stable-superchat-key');
    await api.endAudioSpace('space-uuid');
    await api.listFollowRequests();
    await api.acceptFollowRequest('follower-uuid');
    await api.rejectFollowRequest('follower-uuid');

    final payloads = requests
        .where((request) => request.body.isNotEmpty)
        .map((request) => jsonDecode(request.body) as Map<String, dynamic>)
        .toList();
    expect(requests, hasLength(15));
    expect(requests.take(12).every((request) =>
        request.url.path == '/api/capability' && request.method == 'POST'), isTrue);
    expect(requests[12].url.path, '/api/follow-requests');
    expect(requests[12].method, 'GET');
    expect(requests[13].url.path, '/api/follow-requests');
    expect(requests[14].url.path, '/api/follow-requests');
    expect(requests[13].method, 'POST');
    expect(requests[14].method, 'POST');
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer native-route-contract-token'), isTrue);
    expect(payloads.take(12).map((item) => item['capability']).toList(), [
      'testagram.audio_spaces.list_live',
      'testagram.audio_spaces.get',
      'testagram.audio_spaces.my_status',
      'testagram.audio_spaces.create',
      'testagram.audio_spaces.join',
      'testagram.audio_spaces.request_speaker',
      'testagram.audio_spaces.pending_speaker_requests',
      'testagram.audio_spaces.decide_speaker',
      'testagram.audio_spaces.leave',
      'testagram.audio_spaces.update',
      'testagram.audio_spaces.superchat',
      'testagram.audio_spaces.end',
    ]);
    expect(payloads[3]['input'], {
      'title': 'Kenya builders',
      'description': 'Live discussion',
      'max_audience': 250,
    });
    expect(payloads[7]['input'], {
      'space_id': 'space-uuid',
      'user_id': 'speaker-uuid',
      'decision': 'approved',
    });
    expect(payloads[9]['input'], {
      'space_id': 'space-uuid',
      'title': 'Updated title',
      'description': 'Updated description',
    });
    expect(payloads[10]['input'], {
      'space_id': 'space-uuid',
      'message': 'Great session',
      'amount': '100',
      'idempotency_key': 'stable-superchat-key',
    });
    expect(payloads[12], {'requesterId': 'follower-uuid', 'action': 'accept'});
    expect(payloads[13], {'requesterId': 'follower-uuid', 'action': 'reject'});
    api.close();
  });

  test('rejects invalid Audio Space values before making a request', () {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    expect(() => api.createAudioSpace(title: '', maxAudience: 1), throwsArgumentError);
    expect(() => api.createAudioSpace(title: 'Valid title', maxAudience: 10001), throwsArgumentError);
    expect(() => api.getAudioSpace(''), throwsArgumentError);
    expect(() => api.decideAudioSpaceSpeaker(spaceId: 'space', userId: '', approve: true),
        throwsArgumentError);
    api.close();
  });

  test('maps supported message reactions and deletion to authenticated capabilities', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'message-action-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {}}), 200);
      }),
    );
    await api.reactToMessage(messageId: '123e4567-e89b-42d3-a456-426614174000');
    await api.deleteMessage('123e4567-e89b-42d3-a456-426614174000');
    expect(requests, hasLength(2));
    expect(requests.every((request) => request.method == 'POST' && request.url.path == '/api/capability'), isTrue);
    expect(requests.map((request) => (jsonDecode(request.body) as Map)['capability']).toList(), [
      'testagram.messages.react', 'testagram.messages.delete',
    ]);
    expect((jsonDecode(requests.first.body) as Map)['input'], {
      'message_id': '123e4567-e89b-42d3-a456-426614174000', 'reaction': '❤️', 'remove': false,
    });
    expect((jsonDecode(requests.last.body) as Map)['input'], {
      'message_id': '123e4567-e89b-42d3-a456-426614174000',
    });
    api.close();
  });
  test('maps browsing history list, record and clear to the canonical social route', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'history-contract-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
      }),
    );
    await api.getBrowsingHistory();
    await api.recordBrowsingHistory(entityType: 'post', entityId: '123e4567-e89b-42d3-a456-426614174000', metadata: {'title': 'A Testagram post'});
    await api.clearBrowsingHistory();
    expect(requests.map((request) => request.method).toList(), ['GET', 'POST', 'DELETE']);
    expect(requests.map((request) => request.url.path).toList(), ['/api/social/history', '/api/social/history', '/api/social/history']);
    expect(requests.every((request) => request.headers['authorization'] == 'Bearer history-contract-token'), isTrue);
    expect(jsonDecode(requests[1].body), {
      'entity_type': 'post',
      'entity_id': '123e4567-e89b-42d3-a456-426614174000',
      'metadata': {'title': 'A Testagram post'},
    });
    api.close();
  });
  test('maps post poll and interaction state reads to registered social routes', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-post-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {}}), 200);
      }),
    );
    await api.getPostPoll('post-uuid');
    await api.getPostReactionState('post-uuid');
    await api.getPostRepostState('post-uuid');
    expect(requests.map((request) => request.url.path).toList(), [
      '/api/social/posts/post-uuid/poll',
      '/api/social/posts/post-uuid/reaction',
      '/api/social/posts/post-uuid/reposts',
    ]);
    expect(requests.every((request) => request.method == 'GET'), isTrue);
    api.close();
  });


  test('maps public feed, thread detail/state, history and media routes', () async {
    const threadId = '11111111-1111-4111-8111-111111111111';
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'route-map-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
      }),
    );

    await api.getPublicFeed(limit: 15, before: 'opaque-cursor');
    await api.getThread(threadId);
    await api.deleteThread(threadId);
    await api.listThreadLikes(threadId, limit: 25);
    await api.getThreadLikeState(threadId);
    await api.listThreadReposts(threadId, limit: 30);
    await api.getThreadRepostState(threadId);
    await api.getThreadLikeStates([threadId]);
    await api.getThreadRepostStates([threadId]);
    await api.getThreadBookmarkStates([threadId]);
    await api.getBrowsingHistory();
    await api.recordBrowsingHistory(
      entityType: 'thread',
      entityId: threadId,
      metadata: {'source': 'threads'},
    );
    await api.clearBrowsingHistory();
    await api.listOwnedMedia();
    await api.getPrivateMediaDownloadUrl('private/object/key');

    expect(requests.map((request) => request.method).toList(), [
      'GET', 'GET', 'DELETE', 'GET', 'GET', 'GET', 'GET',
      'POST', 'POST', 'POST', 'GET', 'POST', 'DELETE', 'POST', 'POST',
    ]);
    expect(requests.map((request) => request.url.path).toList(), [
      '/api/feed/public',
      '/api/threads/$threadId',
      '/api/threads/$threadId',
      '/api/threads/$threadId/likes',
      '/api/threads/$threadId/likes/state',
      '/api/threads/$threadId/reposts',
      '/api/threads/$threadId/reposts/state',
      '/api/threads/likes/states',
      '/api/threads/reposts/states',
      '/api/threads/bookmarks/states',
      '/api/social/history',
      '/api/social/history',
      '/api/social/history',
      '/api/media/list',
      '/api/media/private-download-url',
    ]);
    expect(requests.first.url.queryParameters, {'limit': '15', 'before': 'opaque-cursor'});
    expect(jsonDecode(requests[11].body), {
      'entity_type': 'thread',
      'entity_id': threadId,
      'metadata': {'source': 'threads'},
    });
    expect(jsonDecode(requests[14].body), {'key': 'private/object/key'});
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer route-map-token'), isTrue);
    api.close();
  });

  test('rejects invalid thread IDs and history entities before requests', () {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    expect(() => api.getThread('not-a-uuid'), throwsArgumentError);
    expect(() => api.getThreadLikeStates(['not-a-uuid']), throwsArgumentError);
    expect(() => api.recordBrowsingHistory(entityType: 'account', entityId: 'not-a-uuid'),
        throwsArgumentError);
    expect(() => api.getPublicFeed(limit: 51), throwsArgumentError);
    api.close();
  });


  test('registers, lists and revokes push devices through native Backend auth', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-push-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({
          'ok': true,
          'data': {'id': '123e4567-e89b-42d3-a456-426614174000'},
        }), 200);
      }),
    );

    await api.registerPushDevice(
      platform: 'android',
      provider: 'fcm',
      token: 'fcm-device-token-012345678901234567890',
    );
    await api.listPushDevices();
    await api.revokePushDevice('123e4567-e89b-42d3-a456-426614174000');

    expect(requests, hasLength(3));
    expect(requests[0].method, 'POST');
    expect(requests[0].url.path, '/api/me/push-devices');
    expect(jsonDecode(requests[0].body), {
      'platform': 'android',
      'provider': 'fcm',
      'token': 'fcm-device-token-012345678901234567890',
    });
    expect(requests[1].method, 'GET');
    expect(requests[1].url.path, '/api/me/push-devices');
    expect(requests[2].method, 'DELETE');
    expect(requests[2].url.path,
        '/api/me/push-devices/123e4567-e89b-42d3-a456-426614174000');
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer native-push-token'), isTrue);
    api.close();
  });

  test('rejects malformed push registration and device IDs before network access', () {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((_) async => http.Response('{}', 200)),
    );

    expect(() => api.registerPushDevice(
      platform: 'android',
      provider: 'apns',
      token: '01234567890123456789012345678901',
    ), throwsArgumentError);
    expect(() => api.registerPushDevice(
      platform: 'android',
      provider: 'fcm',
      token: 'short',
    ), throwsArgumentError);
    expect(() => api.registerPushDevice(
      platform: 'android',
      provider: 'fcm',
      token: '01234567890123456789012345678901\n',
    ), throwsArgumentError);
    expect(() => api.revokePushDevice('not-a-uuid'), throwsArgumentError);
    api.close();
  });

  group('social drafts, stories and moderation appeals', () {
    test('uses native Backend authentication for private draft and story lifecycle', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-social-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'ok': true, 'data': {}}), 200);
        }),
      );
      const draftId = '123e4567-e89b-42d3-a456-426614174000';
      const storyId = '223e4567-e89b-42d3-a456-426614174000';
      const actionId = '323e4567-e89b-42d3-a456-426614174000';
      const appealId = '423e4567-e89b-42d3-a456-426614174000';

      await api.getSocialDrafts();
      await api.createSocialDraft(
        clientDraftId: 'draft-client-0001',
        content: 'private draft',
        visibility: 'private',
        mediaKeys: const ['users/owner/0123456789abcdef0123456789abcdef'],
        pollPayload: const {'question': 'Choose'},
      );
      await api.getSocialDraft(draftId);
      await api.updateSocialDraft(draftId: draftId, content: 'updated');
      await api.deleteSocialDraft(draftId);
      await api.getSocialStories();
      await api.createSocialStory(
        clientStoryId: 'story-client-0001',
        mediaKey: 'users/owner/0123456789abcdef0123456789abcdef',
        caption: 'Story',
      );
      await api.getSocialStory(storyId);
      await api.recordSocialStoryView(storyId);
      await api.reactToSocialStory(storyId, reaction: '🔥');
      await api.removeSocialStoryReaction(storyId);
      await api.deleteSocialStory(storyId);
      await api.createModerationAppeal(actionId: actionId, reason: 'Please review this decision.');
      await api.getModerationAppealStatus(appealId);

      expect(requests.map((request) => '${request.method} ${request.url.path}').toList(), [
        'GET /api/social/drafts',
        'POST /api/social/drafts',
        'GET /api/social/drafts/$draftId',
        'PUT /api/social/drafts/$draftId',
        'DELETE /api/social/drafts/$draftId',
        'GET /api/social/stories',
        'POST /api/social/stories',
        'GET /api/social/stories/$storyId',
        'POST /api/social/stories/$storyId/views',
        'PUT /api/social/stories/$storyId/reaction',
        'DELETE /api/social/stories/$storyId/reaction',
        'DELETE /api/social/stories/$storyId',
        'POST /api/social/moderation/appeals',
        'GET /api/social/moderation/appeals/$appealId',
      ]);
      expect(jsonDecode(requests[1].body), {
        'client_draft_id': 'draft-client-0001',
        'content': 'private draft',
        'visibility': 'private',
        'media_keys': ['users/owner/0123456789abcdef0123456789abcdef'],
        'poll_payload': {'question': 'Choose'},
      });
      expect(jsonDecode(requests[6].body), {
        'client_story_id': 'story-client-0001',
        'media_key': 'users/owner/0123456789abcdef0123456789abcdef',
        'caption': 'Story',
        'visibility': 'followers',
      });
      expect(jsonDecode(requests[9].body), {'reaction': '🔥'});
      expect(jsonDecode(requests[12].body), {
        'action_id': actionId,
        'reason': 'Please review this decision.',
      });
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer native-social-token'), isTrue);
      api.close();
    });

    test('rejects malformed draft story and appeal IDs before network access', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.getSocialDraft('not-a-uuid'), throwsArgumentError);
      expect(() => api.updateSocialDraft(draftId: 'not-a-uuid', content: 'x'), throwsArgumentError);
      expect(() => api.deleteSocialStory('not-a-uuid'), throwsArgumentError);
      expect(() => api.getModerationAppealStatus('not-a-uuid'), throwsArgumentError);
      expect(() => api.createModerationAppeal(actionId: 'not-a-uuid', reason: 'This is a valid reason'), throwsArgumentError);
      expect(() => api.createSocialDraft(clientDraftId: 'short', content: 'draft'), throwsArgumentError);
      expect(() => api.createSocialStory(clientStoryId: 'short', mediaKey: 'users/a/b'), throwsArgumentError);
      api.close();
    });
  });

  group('social list and private story media contracts', () {
    test('routes social-list lifecycle through authenticated Backend APIs', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'social-list-jwt',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
        }),
      );

      await api.getSocialLists();
      await api.createSocialList(
        name: 'Close friends',
        description: 'A private reading list',
        visibility: 'private',
      );
      await api.getSocialList('123e4567-e89b-42d3-a456-426614174000');
      await api.updateSocialListPin('123e4567-e89b-42d3-a456-426614174000', pinned: true);
      await api.getSocialListMembers('123e4567-e89b-42d3-a456-426614174000');
      await api.addSocialListMember(listId: '123e4567-e89b-42d3-a456-426614174000', userId: '223e4567-e89b-42d3-a456-426614174000');
      await api.removeSocialListMember(listId: '123e4567-e89b-42d3-a456-426614174000', userId: '223e4567-e89b-42d3-a456-426614174000');
      await api.deleteSocialList('123e4567-e89b-42d3-a456-426614174000');

      expect(
        requests.map((request) => '${request.method} ${request.url.path}').toList(),
        [
          'GET /api/social/lists',
          'POST /api/social/lists',
          'GET /api/social/lists/123e4567-e89b-42d3-a456-426614174000',
          'PUT /api/social/lists/123e4567-e89b-42d3-a456-426614174000/pin',
          'GET /api/social/lists/123e4567-e89b-42d3-a456-426614174000/members',
          'POST /api/social/lists/123e4567-e89b-42d3-a456-426614174000/members',
          'DELETE /api/social/lists/123e4567-e89b-42d3-a456-426614174000/members/223e4567-e89b-42d3-a456-426614174000',
          'DELETE /api/social/lists/123e4567-e89b-42d3-a456-426614174000',
        ],
      );
      expect(jsonDecode(requests[1].body), {
        'name': 'Close friends',
        'description': 'A private reading list',
        'visibility': 'private',
      });
      expect(jsonDecode(requests[3].body), {'pinned': true});
      expect(jsonDecode(requests[5].body), {'user_id': '223e4567-e89b-42d3-a456-426614174000'});
      expect(
        requests.every((request) =>
            request.headers['authorization'] == 'Bearer social-list-jwt'),
        isTrue,
      );
      api.close();
    });


    test('rejects malformed private story media keys and unsupported audiences', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(
        () => api.createSocialStory(
          clientStoryId: 'story-client-0001',
          mediaKey: 'users/owner/not-a-private-object-key',
        ),
        throwsArgumentError,
      );
      expect(
        () => api.createSocialStory(
          clientStoryId: 'story-client-0002',
          mediaKey: 'users/owner/0123456789abcdef0123456789abcdef',
          visibility: 'close_friends',
        ),
        throwsArgumentError,
      );
      expect(
        () => api.createSocialStory(
          clientStoryId: 'story-client-0003',
          mediaKey: 'users/owner/0123456789abcdef0123456789abcdef',
          caption: List.filled(1001, 'x').join(),
        ),
        throwsArgumentError,
      );
      api.close();
    });

    test('keeps private story image upload private at intent and completion', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'private-story-jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/media/upload-intent') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/0123456789abcdef0123456789abcdef',
                'url': '/api/media/upload?key=users%2Falice%2F0123456789abcdef0123456789abcdef',
              },
            }), 201);
          }
          if (request.method == 'PUT') return http.Response('', 204);
          if (request.url.path == '/api/media/complete') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/0123456789abcdef0123456789abcdef',
                'status': 'ready',
                'visibility': 'private',
              },
            }), 201);
          }
          return http.Response('unexpected request', 500);
        }),
      );

      final asset = await api.uploadPostImage(
        name: 'story.jpg',
        contentType: 'image/jpeg',
        bytes: [1, 2, 3],
        visibility: 'private',
      );

      expect(asset['visibility'], 'private');
      expect(jsonDecode(requests.first.body)['visibility'], 'private');
      expect(jsonDecode(requests.last.body)['visibility'], 'private');
      expect(requests.map((request) => request.method), ['POST', 'PUT', 'POST']);
      expect(requests.first.headers['authorization'], 'Bearer private-story-jwt');
      expect(requests.last.headers['authorization'], 'Bearer private-story-jwt');
      api.close();
    });

    test('keeps private story video upload private at intent and completion', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'private-story-video-jwt',
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/media/upload-intent') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/1123456789abcdef0123456789abcdef',
                'url': '/api/media/upload?key=users%2Falice%2F1123456789abcdef0123456789abcdef',
              },
            }), 201);
          }
          if (request.method == 'PUT') return http.Response('', 204);
          if (request.url.path == '/api/media/complete') {
            return http.Response(jsonEncode({
              'ok': true,
              'data': {
                'key': 'users/alice/1123456789abcdef0123456789abcdef',
                'status': 'ready',
                'visibility': 'private',
              },
            }), 201);
          }
          return http.Response('unexpected request', 500);
        }),
      );

      final asset = await api.uploadPostVideo(
        name: 'story.mp4',
        contentType: 'video/mp4',
        bytes: [1, 2, 3],
        visibility: 'private',
      );

      expect(asset['visibility'], 'private');
      expect(jsonDecode(requests.first.body)['visibility'], 'private');
      expect(jsonDecode(requests.first.body)['content_type'], 'video/mp4');
      expect(jsonDecode(requests.last.body)['visibility'], 'private');
      expect(requests.map((request) => request.method), ['POST', 'PUT', 'POST']);
      expect(requests.first.headers['authorization'], 'Bearer private-story-video-jwt');
      expect(requests.last.headers['authorization'], 'Bearer private-story-video-jwt');
      api.close();
    });

    test('uses the canonical public default audience for private drafts', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.testagram.site'),
        getAccessToken: ({bool forceRefresh = false}) async => 'draft-default-jwt',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'ok': true, 'data': {'id': 'draft-id'}}), 200);
        }),
      );

      await api.createSocialDraft(
        clientDraftId: 'draft-client-default',
        content: 'A private draft with public publish intent',
      );
      await api.updateSocialDraft(
        draftId: '123e4567-e89b-42d3-a456-426614174000',
        content: 'Updated draft content',
      );

      expect(jsonDecode(requests[0].body)['visibility'], 'public');
      expect(jsonDecode(requests[1].body)['visibility'], 'public');
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer draft-default-jwt'), isTrue);
      api.close();
    });
  });

  test('native post detail and engagement use Main canonical social routes', () async {
    const postKey = 'https://creator.blogspot.com/2026/12/native-post.html';
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-post-jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'post': {
              'id': postKey,
              'post_key': postKey,
              'title': 'Creator update',
              'content': '<p>Hello <strong>Testagram</strong></p>',
              'provider': 'blogger',
              'video': postKey,
              'image_url': 'https://blogger.googleusercontent.com/thumb.jpg',
              'profiles': {'username': 'creator_1', 'display_name': 'Creator One'},
            },
          }), 200);
        }
        if (request.url.path == '/api/feed/engagement') {
          return http.Response(jsonEncode({
            'reactions': {postKey: {'count': 4, 'liked': true}},
            'reposts': {postKey: {'count': 2, 'reposted': false}},
          }), 200);
        }
        if (request.url.path == '/api/bookmarks' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'bookmarks': [{'post_key': postKey}],
          }), 200);
        }
        if (request.url.path == '/api/comments' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'comments': [{'id': 'comment-1', 'body': 'A reply', 'created_at': '2026-12-19'}],
          }), 200);
        }
        if (request.url.path == '/api/comments' && request.method == 'POST') {
          return http.Response(jsonEncode({
            'comment': {'id': 'comment-2', 'body': 'New reply'},
            'created': true,
          }), 201);
        }
        if (request.url.path == '/api/post-interactions') {
          return http.Response(jsonEncode({
            'items': [{'id': 'member-2', 'profile': {'display_name': 'Another member'}}],
            'hasMore': false,
          }), 200);
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
    );

    final post = await api.getPost(postKey);
    expect((post['data'] as Map)['content'], 'Hello Testagram');
    expect((post['data'] as Map)['provider'], 'blogger');

    final engagement = await api.getPostInteractionSummary(postKey);
    final state = engagement['data'] as Map;
    expect(state['likes'], 4);
    expect(state['is_liked'], isTrue);
    expect(state['reposts'], 2);
    expect(state['is_reposted'], isFalse);
    expect(state['is_bookmarked'], isTrue);

    await api.recordPostView(postKey);
    await api.reactToPost(postKey);
    await api.removePostReaction(postKey);
    await api.repostPost(postKey);
    await api.removePostRepost(postKey);
    await api.bookmarkPost(postKey);
    await api.removePostBookmark(postKey);
    final replies = await api.listPostReplies(postKey);
    expect(((replies['data'] as Map)['items'] as List).first['content'], 'A reply');
    await api.createPostReply(postKey, 'New reply');
    final interactions = await api.listPostInteractions(postKey, kind: 'likes');
    expect(((interactions['data'] as Map)['items'] as List).length, 1);

    expect(requests.map((request) => request.url.path), contains('/api/posts'));
    expect(requests.map((request) => request.url.path), contains('/api/post-views'));
    expect(requests.map((request) => request.url.path), contains('/api/reactions'));
    expect(requests.map((request) => request.url.path), contains('/api/reposts'));
    expect(requests.map((request) => request.url.path), contains('/api/comments'));
    expect(requests.map((request) => request.url.path), contains('/api/post-interactions'));
    expect(requests.any((request) => request.url.path.startsWith('/api/social/posts/')), isFalse);
    expect(requests.first.headers['authorization'], 'Bearer native-post-jwt');
    api.close();
  });

}
