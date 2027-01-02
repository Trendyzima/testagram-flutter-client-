import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'package:testagram/core/main_blogger_api.dart';
import 'package:testagram/core/direct_blogger_publisher.dart';

class _FakeDirectBloggerPublisher extends DirectBloggerPublisher {
  _FakeDirectBloggerPublisher() : super();
  bool called = false;
  bool existingPost = false;
  String? operationKey;
  String? expectedSubject;
  String? expectedEmail;
  String? expectedClientId;
  int? providerFailureStatusToReport;

  @override
  Future<Map<String, dynamic>> publish({
    required String blogId,
    required String title,
    required String content,
    required List<String> labels,
    required String idempotencyKey,
    required String publishMarker,
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required String googleServerClientId,
    required Future<bool> Function() beforeInsert,
    required Future<void> Function(int statusCode) recordProviderFailure,
  }) async {
    called = true;
    if (!existingPost && !await beforeInsert()) {
      throw const DirectBloggerPublishException('Main provider claim rejected the insert.');
    }
    operationKey = idempotencyKey;
    expectedSubject = expectedGoogleSubject;
    expectedEmail = expectedGoogleEmail;
    expectedClientId = googleServerClientId;
    if (providerFailureStatusToReport != null) {
      await recordProviderFailure(providerFailureStatusToReport!);
    }
    return {
      'post': {'id': '123456789012346', 'url': 'https://owner.blogspot.com/2027/01/direct.html', 'published': '2027-01-01T10:00:00Z'},
      'publishStatus': 'succeeded',
      'route': 'direct',
      'duplicate': existingPost,
    };
  }
}

void main() {
  const origin = 'https://api.blueski.top';

  test('reads the authenticated Main profile and connected Blogger blogs', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'user': {'id': 'user-1', 'email': 'creator@example.test'},
          'blogs': [{'blog_id': '12345678901', 'name': 'Creator blog', 'role': 'ADMIN'}],
          'preferredBlogId': '12345678901',
        }), 200);
      }),
    );

    final response = await api.getMe();
    expect(captured.url.path, '/api/me');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(response['user']['email'], 'creator@example.test');
    expect(response['blogs'].first['blog_id'], '12345678901');
    api.close();
  });

  test('uses Main unified public posts feed rather than the unrelated home-feed API', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'feed': {'entry': []}}), 200);
      }),
    );

    await api.getPublicFeed();
    expect(captured.url.path, '/api/public/posts');
    expect(captured.url.queryParameters['maxResults'], '40');
    expect(captured.headers.containsKey('authorization'), isFalse);
    expect(captured.headers['cache-control'], 'no-cache');
    expect(captured.headers['pragma'], 'no-cache');
    api.close();
  });

  test('starts native Blogger OAuth through the central Main authorization route', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'authorizationUrl': 'https://accounts.google.com/o/oauth2/v2/auth?state=test',
          'expiresIn': 600,
        }), 200);
      }),
    );

    final response = await api.startBloggerAuthorization(
      state: 'testagram_mobile_blogger_v1_abcdefghijklmnopqrstuvwxyz123456',
      codeVerifier: 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-abc',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/mobile/blogger/authorization/start');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(jsonDecode(captured.body), {
      'state': 'testagram_mobile_blogger_v1_abcdefghijklmnopqrstuvwxyz123456',
      'code_verifier': 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-abc',
    });
    expect(response['authorizationUrl'], startsWith('https://accounts.google.com/'));
    api.close();
  });

  test('starts an authenticated member-owned Blogger post sync through Main', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'syncQueued': true,
          'scope': 'member-owned-public-posts',
        }), 202);
      }),
    );

    final response = await api.syncConnectedBlogs();
    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/blogs/sync');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(response['syncQueued'], isTrue);
    api.close();
  });

  test('reads the public global Blogger feed revision without requiring a connected Blogger account', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'revision': 42, 'updatedAt': '2026-12-31 15:00:00'}), 200);
      }),
    );

    final status = await api.getPublicBloggerFeedRevision();
    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/public/blogger-feed-revision');
    expect(captured.headers.containsKey('authorization'), isFalse);
    expect(captured.headers.containsKey('cache-control'), isFalse);
    expect(captured.headers.containsKey('pragma'), isFalse);
    expect(status['revision'], 42);
    api.close();
  });

  test('reads authenticated first-sync readiness for member-owned Blogger blogs', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'syncing': false,
          'ready': true,
          'totalBlogs': 2,
          'readyBlogs': 2,
          'pendingBlogs': 0,
          'fullCrawlBlogs': 1,
          'indexedPosts': 37,
        }), 200);
      }),
    );

    final status = await api.getBloggerSyncStatus();
    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/blogs/sync-status');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(status['ready'], isTrue);
    expect(status['totalBlogs'], 2);
    expect(status['indexedPosts'], 37);
    api.close();
  });

  test('saves a profile avatar by verified Blogger media asset ID', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'profileUrl': 'https://blueski.top/@creator',
          'customAvatarUrl': 'https://blogger.googleusercontent.com/avatar.jpg',
          'avatarUrl': 'https://blogger.googleusercontent.com/avatar.jpg',
        }), 200);
      }),
    );

    final result = await api.updateProfileLink(
      username: 'creator_123',
      bio: 'Hello',
      website: 'https://example.com',
      location: 'Nairobi, Kenya',
      avatarMediaAssetId: 'med_verified_avatar_123',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/profiles/link');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['username'], 'creator_123');
    expect(body['avatarMediaAssetId'], 'med_verified_avatar_123');
    expect(body.containsKey('avatarUrl'), isFalse);
    expect(result['customAvatarUrl'], 'https://blogger.googleusercontent.com/avatar.jpg');
    api.close();
  });

  test('publishes through Main Blogger endpoint with canonical media source reference', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'post': {'id': 'post-1', 'published': true, 'publishStatus': 'succeeded'},
        }), 200);
      }),
    );

    final response = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Hello Blogger',
      content: '<p>Hello world</p>',
      sourceMediaAssetId: 'med_123456789012',
      idempotencyKey: 'testagram-mobile-key-1234567890',
    );

    expect(captured.url.path, '/api/posts');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(captured.headers['idempotency-key'], 'testagram-mobile-key-1234567890');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['blogId'], '12345678901');
    expect(body['sourceMediaAssetId'], 'med_123456789012');
    expect(body['draft'], false);
    expect(response['post']['publishStatus'], 'succeeded');
    api.close();
  });

  test('fails closed when Main does not return its public Google OAuth client ID', () async {
    final direct = _FakeDirectBloggerPublisher();
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'error': 'Hybrid relay unavailable',
            'publishStatus': 'failed',
            'route': 'hybrid',
            'failureStage': 'relay_unavailable',
          }), 503);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'bloggerOnboarding': {
              'googleSubject': 'google-subject-123',
              'googleEmail': 'creator@example.test',
            },
            'blogs': [{'blog_id': '12345678901', 'role': 'ADMIN'}],
          }), 200);
        }
        return http.Response(jsonEncode({'error': 'unexpected route'}), 500);
      }),
    );

    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Must not publish without the expected OAuth audience',
        content: '<p>Body</p>',
        idempotencyKey: 'same-mobile-operation-key-123456',
      ),
      throwsA(anything),
    );
    expect(direct.called, isFalse);
    api.close();
  });

  test('uses direct Blogger route after a definitive hybrid admission failure with the same key', () async {
    final direct = _FakeDirectBloggerPublisher();
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          expect(request.headers['idempotency-key'], 'same-mobile-operation-key-123456');
          return http.Response(jsonEncode({
            'error': 'Hybrid admission is rate limited',
            'publishStatus': 'failed',
            'route': 'hybrid',
            'failureStage': 'hybrid_admission',
          }), 429);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'bloggerOnboarding': {
              'googleSubject': 'google-subject-123',
              'googleEmail': 'creator@example.test',
              'googleClientId': '123456789-test.apps.googleusercontent.com',
            },
            'blogs': [
              {'blog_id': '12345678901', 'role': 'ADMIN'},
            ],
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-admit') {
          final admission = jsonDecode(request.body) as Map<String, dynamic>;
          expect(admission['blogId'], '12345678901');
          expect(admission['idempotencyKey'], 'same-mobile-operation-key-123456');
          return http.Response(jsonEncode({'accepted': true, 'publishStatus': 'processing', 'publishMarker': 'tgpub_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'}), 200);
        }
        if (request.url.path == '/api/posts/direct-provider-claim') {
          final claim = jsonDecode(request.body) as Map<String, dynamic>;
          expect(claim['blogId'], '12345678901');
          expect(claim['idempotencyKey'], 'same-mobile-operation-key-123456');
          return http.Response(jsonEncode({'claimed': true, 'providerStarted': true, 'providerAttemptId': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'}), 200);
        }
        if (request.url.path == '/api/posts/direct-reconcile') {
          final receipt = jsonDecode(request.body) as Map<String, dynamic>;
          expect(receipt['blogId'], '12345678901');
          expect(receipt['postId'], '123456789012346');
          expect(receipt['idempotencyKey'], 'same-mobile-operation-key-123456');
          return http.Response(jsonEncode({
            'id': '123456789012346',
            'publishStatus': 'succeeded',
            'route': 'direct',
          }), 200);
        }
        return http.Response('not found', 404);
      }),
    );

    final result = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Direct fallback',
      content: '<p>Body</p>',
      idempotencyKey: 'same-mobile-operation-key-123456',
    );

    expect(direct.called, isTrue);
    expect(direct.operationKey, 'same-mobile-operation-key-123456');
    expect(direct.expectedSubject, 'google-subject-123');
    expect(direct.expectedEmail, 'creator@example.test');
    expect(direct.expectedClientId, '123456789-test.apps.googleusercontent.com');
    expect(result['route'], 'direct');
    expect(result['publishStatus'], 'succeeded');
    expect(result['reconciliationStatus'], 'succeeded');
    api.close();
  });

  test('resumes a direct provider-started operation after an interrupted app session', () async {
    final direct = _FakeDirectBloggerPublisher()..existingPost = true;
    var directAdmissionCalls = 0;
    var providerClaimCalls = 0;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'error': 'The direct Blogger provider attempt has an existing owner.',
            'publishStatus': 'processing',
            'route': 'direct',
            'failureStage': 'direct_provider_started',
          }), 409);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'bloggerOnboarding': {
              'googleSubject': 'google-subject-123',
              'googleEmail': 'creator@example.test',
              'googleClientId': '123456789-test.apps.googleusercontent.com',
            },
            'blogs': [{'blog_id': '12345678901', 'role': 'ADMIN'}],
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-admit') {
          directAdmissionCalls++;
          expect(jsonDecode(request.body)['idempotencyKey'],
              'same-mobile-operation-key-123456');
          return http.Response(jsonEncode({
            'accepted': true,
            'publishStatus': 'processing',
            'route': 'direct',
            'providerStarted': true,
            'providerAttemptId': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
            'publishMarker': 'tgpub_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-provider-claim') {
          providerClaimCalls++;
          return http.Response(jsonEncode({'claimed': false}), 409);
        }
        if (request.url.path == '/api/posts/direct-reconcile') {
          final receipt = jsonDecode(request.body) as Map<String, dynamic>;
          expect(receipt['idempotencyKey'], 'same-mobile-operation-key-123456');
          expect(receipt['postId'], '123456789012346');
          return http.Response(jsonEncode({
            'id': '123456789012346',
            'publishStatus': 'succeeded',
            'route': 'direct',
          }), 200);
        }
        return http.Response('not found', 404);
      }),
    );

    final result = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Resume direct publication',
      content: '<p>Body</p>',
      idempotencyKey: 'same-mobile-operation-key-123456',
    );

    expect(direct.called, isTrue);
    expect(direct.operationKey, 'same-mobile-operation-key-123456');
    expect(directAdmissionCalls, 1);
    expect(providerClaimCalls, 0,
        reason: 'the direct preflight found the existing post before any new insert claim');
    expect(result['duplicate'], isTrue);
    expect(result['reconciliationStatus'], 'succeeded');
    api.close();
  });

  test('resumes provider-started direct publishing with its original failure receipt identity', () async {
    final direct = _FakeDirectBloggerPublisher()
      ..existingPost = true
      ..providerFailureStatusToReport = 429;
    var providerFailureReceipts = 0;
    var providerClaimCalls = 0;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'error': 'The previous direct provider attempt may have reached Blogger.',
            'publishStatus': 'unknown',
            'route': 'direct',
            'failureStage': 'direct_provider_started',
          }), 409);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'bloggerOnboarding': {
              'googleSubject': 'google-subject-123',
              'googleEmail': 'creator@example.test',
              'googleClientId': '123456789-test.apps.googleusercontent.com',
            },
            'blogs': [{'blog_id': '12345678901', 'role': 'ADMIN'}],
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-admit') {
          return http.Response(jsonEncode({
            'accepted': true,
            'publishStatus': 'processing',
            'route': 'direct',
            'providerStarted': true,
            'providerAttemptId': 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
            'publishMarker': 'tgpub_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-provider-claim') {
          providerClaimCalls++;
          return http.Response(jsonEncode({'claimed': false}), 409);
        }
        if (request.url.path == '/api/posts/direct-provider-failure') {
          providerFailureReceipts++;
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          expect(payload['providerAttemptId'], 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB');
          expect(payload['providerStatus'], 429);
          return http.Response(jsonEncode({
            'recorded': true,
            'publishStatus': 'failed',
            'route': 'direct',
            'failureStage': 'provider',
            'upstreamStatus': 429,
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-reconcile') {
          return http.Response(jsonEncode({
            'id': '123456789012346',
            'publishStatus': 'succeeded',
            'route': 'direct',
          }), 200);
        }
        return http.Response('not found', 404);
      }),
    );

    final result = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Resume direct publication',
      content: '<p>Body</p>',
      idempotencyKey: 'same-mobile-operation-key-123456',
    );

    expect(direct.called, isTrue);
    expect(providerClaimCalls, 0,
        reason: 'a resumed provider-started operation must not claim a second insert');
    expect(providerFailureReceipts, 1);
    expect(result['route'], 'direct');
    expect(result['reconciliationStatus'], 'succeeded');
    api.close();
  });

  test('resumes a direct route after a recorded direct-provider quota rejection', () async {
    final direct = _FakeDirectBloggerPublisher();
    var providerClaimCalls = 0;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'error': 'The previous direct insert was rejected by Blogger quota.',
            'publishStatus': 'failed',
            'route': 'direct',
            'failureStage': 'provider',
            'upstreamStatus': 429,
          }), 429);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'bloggerOnboarding': {
              'googleSubject': 'google-subject-123',
              'googleEmail': 'creator@example.test',
              'googleClientId': '123456789-test.apps.googleusercontent.com',
            },
            'blogs': [{'blog_id': '12345678901', 'role': 'ADMIN'}],
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-admit') {
          return http.Response(jsonEncode({
            'accepted': true,
            'publishStatus': 'processing',
            'route': 'direct',
            'publishMarker': 'tgpub_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-provider-claim') {
          providerClaimCalls++;
          return http.Response(jsonEncode({
            'claimed': true,
            'providerStarted': true,
            'providerAttemptId': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-reconcile') {
          return http.Response(jsonEncode({
            'id': '123456789012346',
            'publishStatus': 'succeeded',
            'route': 'direct',
          }), 200);
        }
        return http.Response('not found', 404);
      }),
    );

    final result = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Retry after provider quota',
      content: '<p>Body</p>',
      idempotencyKey: 'same-mobile-operation-key-123456',
    );

    expect(direct.called, isTrue);
    expect(direct.operationKey, 'same-mobile-operation-key-123456');
    expect(providerClaimCalls, 1);
    expect(result['route'], 'direct');
    expect(result['reconciliationStatus'], 'succeeded');
    api.close();
  });

  test('does not bypass Main admission when an edge 429 has no canonical route receipt', () async {
    final direct = _FakeDirectBloggerPublisher();
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          return http.Response('<html>Cloudflare rate limit</html>', 429);
        }
        return http.Response('not found', 404);
      }),
    );

    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Edge rate-limit fallback',
        content: '<p>Body</p>',
        idempotencyKey: 'same-mobile-operation-key-123456',
      ),
      throwsA(isA<BloggerPublishingException>().having((error) => error.statusCode, 'statusCode', 429)),
    );
    expect(direct.called, isFalse);
    api.close();
  });

  test('keeps direct Blogger success visible when Main receipt reconciliation is unavailable', () async {
    final direct = _FakeDirectBloggerPublisher();
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async {
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'error': 'Hybrid relay unavailable',
            'publishStatus': 'failed',
            'failureStage': 'relay_unavailable',
          }), 503);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({
            'bloggerOnboarding': {
              'googleSubject': 'google-subject-123',
              'googleEmail': 'creator@example.test',
              'googleClientId': '123456789-test.apps.googleusercontent.com',
            },
            'blogs': [
              {'blog_id': '12345678901', 'role': 'ADMIN'},
            ],
          }), 200);
        }
        if (request.url.path == '/api/posts/direct-admit') {
          return http.Response(jsonEncode({'accepted': true, 'publishStatus': 'processing', 'publishMarker': 'tgpub_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'}), 200);
        }
        if (request.url.path == '/api/posts/direct-provider-claim') {
          return http.Response(jsonEncode({'claimed': true, 'providerStarted': true, 'providerAttemptId': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'}), 200);
        }
        if (request.url.path == '/api/posts/direct-reconcile') {
          return http.Response(jsonEncode({
            'error': 'Main reconciliation temporarily unavailable',
          }), 503);
        }
        return http.Response('not found', 404);
      }),
    );

    final result = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Direct fallback',
      content: '<p>Body</p>',
      idempotencyKey: 'same-mobile-operation-key-123456',
    );

    expect(result['publishStatus'], 'succeeded');
    expect(result['route'], 'direct');
    expect(result['reconciliationStatus'], 'pending');
    api.close();
  });

  test('does not race direct Blogger against a Blogger-provider 429', () async {
    final direct = _FakeDirectBloggerPublisher();
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async => http.Response(jsonEncode({
        'error': 'Blogger quota exceeded',
        'publishStatus': 'failed',
        'route': 'hybrid',
        'failureStage': 'provider',
      }), 429)),
    );

    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Provider limited',
        content: '<p>Body</p>',
        idempotencyKey: 'same-mobile-operation-key-123456',
      ),
      throwsA(isA<BloggerPublishingException>()
          .having((error) => error.statusCode, 'statusCode', 429)
          .having((error) => error.failureStage, 'failureStage', 'provider')),
    );
    expect(direct.called, isFalse);
    api.close();
  });

  test('keeps media-draft operations on the hybrid path instead of direct fallback', () async {
    final direct = _FakeDirectBloggerPublisher();
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      directBloggerPublisher: direct,
      client: MockClient((request) async => http.Response(jsonEncode({
        'error': 'Hybrid admission is rate limited',
        'publishStatus': 'failed',
        'route': 'hybrid',
        'failureStage': 'hybrid_admission',
      }), 429)),
    );

    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Media draft',
        content: '<p>Body</p>',
        sourceMediaAssetId: 'med_123456789012',
        idempotencyKey: 'same-mobile-operation-key-123456',
      ),
      throwsA(isA<BloggerPublishingException>()
          .having((error) => error.statusCode, 'statusCode', 429)),
    );
    expect(direct.called, isFalse);
    api.close();
  });

  test('sends photo bytes through Main Mail2Blogger, not an object store', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_1234567890123456',
          'uploadStatus': 'processing_blogger_email',
          'provider': 'blogger-mail2blogger',
          'emailAccepted': true,
        }), 202);
      }),
    );

    final result = await api.uploadImage(
      blogId: '12345678901',
      file: XFile.fromData(Uint8List.fromList([1, 2, 3, 4]), name: 'photo.jpg', mimeType: 'image/jpeg'),
      altText: 'Test photo',
      idempotencyKey: 'mobile-stable-image-key-123456',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/media/upload');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(captured.headers['content-type'], startsWith('multipart/form-data;'));
    expect(captured.body, contains('12345678901'));
    expect(captured.body, contains('filename='));
    expect(captured.body, contains('.jpeg'));
    expect(captured.body, contains('mobile-stable-image-key-123456'));
    expect(result['idempotencyKey'], 'mobile-stable-image-key-123456');
    expect(result['provider'], 'blogger-mail2blogger');
    expect(result['uploadStatus'], 'processing_blogger_email');
    expect(result.containsKey('media'), isFalse,
        reason: 'Gmail acceptance must not be treated as verified Blogger storage.');
    expect(result['uploadStatus'], 'processing_blogger_email');
    expect(result['idempotencyKey'], isA<String>());
    api.close();
  });

  test('creates a member-owned Blogger editor upload session for video bytes', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_1234567890123456',
          'uploadStatus': 'awaiting_blogger_editor_upload',
          'postId': '98765432101',
          'binaryUploaded': false,
          'provider': 'blogger',
          'dashboardUrl': 'https://draft.blogger.com/blog/posts/12345678901',
        }), 202);
      }),
    );

    final result = await api.prepareBloggerEditorUpload(
      blogId: '12345678901',
      file: XFile.fromData(Uint8List.fromList([1, 2, 3, 4]),
        name: 'clip.mp4', mimeType: 'video/mp4'),
      mediaType: 'video',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/media/upload-session');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['blogId'], '12345678901');
    expect(body['mediaType'], 'video');
    expect(body['mimeType'], 'video/mp4');
    expect(body['filename'], 'testagram-upload.mp4');
    expect(body['bytes'], 4);
    expect(result['binaryUploaded'], isFalse);
    expect(result['provider'], 'blogger');
    expect(result['idempotencyKey'], isA<String>());
    api.close();
  });

  test('creates a Blogger editor upload session for photo bytes', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_1234567890123457',
          'uploadStatus': 'awaiting_blogger_editor_upload',
          'postId': '98765432102',
          'binaryUploaded': false,
          'provider': 'blogger',
          'dashboardUrl': 'https://draft.blogger.com/blog/posts/12345678902',
        }), 202);
      }),
    );

    final result = await api.prepareBloggerEditorUpload(
      blogId: '12345678901',
      file: XFile.fromData(Uint8List.fromList([1, 2, 3]),
        name: 'photo.jpg', mimeType: 'image/jpeg'),
      mediaType: 'image',
      idempotencyKey: 'testagram-profile-media-session-123456',
    );

    expect(captured.url.path, '/api/media/upload-session');
    expect((jsonDecode(captured.body) as Map<String, dynamic>)['idempotencyKey'],
        'testagram-profile-media-session-123456');
    expect(result['idempotencyKey'], 'testagram-profile-media-session-123456');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['mediaType'], 'image');
    expect(body['mimeType'], 'image/jpeg');
    expect(body['filename'], 'testagram-upload.jpeg');
    expect(result['binaryUploaded'], isFalse);
    api.close();
  });

  test('keeps direct Mail2Blogger limits separate from the larger Blogger editor limit', () {
    expect(
      MainBloggerApi.supportsDirectMail2BloggerImage(3 * 1024 * 1024, 'image/jpeg'),
      isTrue,
    );
    expect(
      MainBloggerApi.supportsDirectMail2BloggerImage(3 * 1024 * 1024 + 1, 'image/jpeg'),
      isFalse,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(3 * 1024 * 1024 + 1, 'image/jpeg'),
      isTrue,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(15 * 1024 * 1024, 'image/webp'),
      isTrue,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(15 * 1024 * 1024 + 1, 'image/avif'),
      isFalse,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(1024, 'image/svg+xml'),
      isFalse,
    );
  });

  test('creates a Blogger editor session for an image larger than 3 MB', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_largeimage123456',
          'uploadStatus': 'awaiting_blogger_editor_upload',
          'postId': '98765432101',
          'binaryUploaded': false,
          'provider': 'blogger',
          'dashboardUrl': 'https://draft.blogger.com/blog/posts/12345678901',
        }), 202);
      }),
    );

    final result = await api.prepareBloggerEditorUpload(
      blogId: '12345678901',
      file: XFile.fromData(
        Uint8List(4 * 1024 * 1024),
        name: 'large-photo.webp',
        mimeType: 'image/webp',
      ),
      mediaType: 'image',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/media/upload-session');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['blogId'], '12345678901');
    expect(body['mediaType'], 'image');
    expect(body['mimeType'], 'image/webp');
    expect(body['bytes'], 4 * 1024 * 1024);
    expect(result['uploadStatus'], 'awaiting_blogger_editor_upload');
    expect(result['binaryUploaded'], isFalse);
    expect(result['idempotencyKey'], isA<String>());
    api.close();
  });

  test('reads owned media as Blogger-origin assets with D1 metadata only', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'media': [{
          'id': 'med_123456789012345678901234',
          'blog_id': '12345678901',
          'media_url': 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/photo.webp',
          'mime_type': 'image/webp',
          'storage_provider': 'blogger',
          'bytes': 12345,
        }]}), 200);
      }),
    );
    final result = await api.getOwnedMedia(blogId: '12345678901');
    expect(captured.url.path, '/api/media');
    expect(captured.url.queryParameters['blogId'], '12345678901');
    expect(result['media'].single['storage_provider'], 'blogger');
    expect(result['media'].single['media_url'], startsWith('https://blogger.googleusercontent.com/'));
    api.close();
  });

  test('upload reconciliation returns Blogger storage provider metadata', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_123456789012345678901234',
          'uploadStatus': 'verified',
          'media': {
            'id': 'med_123456789012345678901234',
            'blog_id': '12345678901',
            'media_url': 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/photo.webp',
            'mime_type': 'image/webp',
            'storage_provider': 'blogger',
          },
        }), 200);
      }),
    );
    final result = await api.getUploadStatus('mobile-idempotency-key-1234567890');
    expect(captured.url.path, '/api/media/upload-status');
    expect(result['media']['storage_provider'], 'blogger');
    api.close();
  });
  test('syncs Blogger media draft through Main reconciliation route', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'post': {'id': '98765432101', 'status': 'DRAFT'},
          'media': {'registeredVideos': []},
        }), 200);
      }),
    );

    await api.syncBloggerDraft(blogId: '12345678901', postId: '98765432101', status: 'DRAFT');
    expect(captured.url.path, '/api/media/draft-sync');
    expect(jsonDecode(captured.body), {
      'blogId': '12345678901',
      'postId': '98765432101',
      'status': 'DRAFT',
    });
    api.close();
  });

  test('refreshes every connected Blogger blog through the Main Worker', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'onboardingStatus': 'connected',
          'blogs': [
            {'blog_id': '12345678901', 'name': 'Creator one', 'role': 'ADMIN'},
            {'blog_id': '12345678902', 'name': 'Creator two', 'role': 'AUTHOR'},
          ],
        }), 200);
      }),
    );

    final result = await api.refreshConnectedBlogs();
    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/blogs/refresh');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(result['onboardingStatus'], 'connected');
    expect(result['blogs'], hasLength(2));
    api.close();
  });


  test('searches the same Main unified discovery index as Blueski web', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'query': 'creator',
          'people': [],
          'posts': [],
          'communities': [],
          'questions': [],
          'answers': [],
          'pages': [],
          'media': [],
          'hashtags': [],
        }), 200);
      }),
    );

    final result = await api.search(' creator ');
    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/search');
    expect(captured.url.queryParameters['q'], 'creator');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(result['query'], 'creator');
    api.close();
  });

  test('loads public topics without requiring a mobile bearer token', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'topics': [{'name': 'Technology', 'count': 4}]}), 200);
      }),
    );

    final result = await api.getPublicTopics();
    expect(captured.url.path, '/api/public/topics');
    expect(captured.headers.containsKey('authorization'), isFalse);
    expect(result['topics'].first['name'], 'Technology');
    api.close();
  });

  test('loads member suggestions and notification inbox through Main', () async {
    final paths = <String>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/members/suggested') {
          return http.Response(jsonEncode({'suggestions': [{'id': 'member-1'}]}), 200);
        }
        return http.Response(jsonEncode({'notifications': [{'id': 'notice-1'}], 'unread': 1}), 200);
      }),
    );

    final suggestions = await api.getSuggestedMembers();
    final notifications = await api.getNotifications();
    expect(paths, ['/api/members/suggested', '/api/notifications']);
    expect(suggestions['suggestions'].first['id'], 'member-1');
    expect(notifications['notifications'].first['id'], 'notice-1');
    expect(notifications['unread'], 1);
    api.close();
  });

  test('reads metadata-only direct-message inbox and thread through Main', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.queryParameters.containsKey('with')) {
          return http.Response(jsonEncode({'messages': [
            {'id': 'm-1', 'sender_id': 'member-2', 'recipient_id': 'member-1', 'created_at': '2026-12-22T10:00:00Z', 'read_at': null},
          ]}), 200);
        }
        return http.Response(jsonEncode({'conversations': [
          {'id': 'm-1', 'sender_id': 'member-2', 'recipient_id': 'member-1', 'created_at': '2026-12-22T10:00:00Z', 'user_id': 'member-2', 'display_name': 'Creator', 'avatar_url': null, 'unread_count': 1},
        ], 'unread': 1}), 200);
      }),
    );
    final inbox = await api.getMessageInbox();
    final thread = await api.getMessageThread('member-2');
    expect(requests.map((r) => r.url.path), ['/api/messages', '/api/messages']);
    expect(requests.first.url.queryParameters, isEmpty);
    expect(requests.last.url.queryParameters, {'with': 'member-2'});
    expect(requests.every((r) => r.method == 'GET'), isTrue);
    expect(inbox['unread'], 1);
    expect((inbox['conversations'] as List).first['user_id'], 'member-2');
    expect((thread['messages'] as List).first.containsKey('body'), isFalse);
    api.close();
  });

  test('marks a notification read through the authenticated Main route', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'read': true}), 200);
      }),
    );

    final result = await api.markNotificationRead('notice-1');
    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/notifications/read');
    expect(jsonDecode(captured.body), {'notificationId': 'notice-1'});
    expect(result['read'], isTrue);
    api.close();
  });


  test('calls the contracted Main Federation discovery endpoint with bounded pagination and auth', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'posts': [], 'nextOffset': null}), 200);
      }),
    );

    await api.getFederatedDiscovery(limit: 500, offset: -3);
    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/federation/discovery');
    expect(captured.url.queryParameters, {'limit': '100', 'offset': '0'});
    expect(captured.headers['authorization'], startsWith('Bearer '));
    api.close();
  });

  test('uses the same Main Federation follow and reply contracts as the Worker', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'queued': true}), 202);
      }),
    );

    await api.setFederatedFollow(
      actorUrl: 'https://remote.example/users/creator',
      following: true,
    );
    await api.setFederatedFollow(
      actorUrl: 'https://remote.example/users/creator',
      following: false,
    );
    await api.replyToFederatedPost(
      objectId: 'https://remote.example/posts/123',
      content: 'A federated reply',
    );

    expect(requests.map((request) => request.method).toList(), ['POST', 'DELETE', 'POST']);
    expect(requests.map((request) => request.url.path).toSet(), {
      '/api/federation/follow',
      '/api/federation/replies',
    });
    expect(jsonDecode(requests[0].body), {'actorUrl': 'https://remote.example/users/creator'});
    expect(jsonDecode(requests[2].body), {
      'objectId': 'https://remote.example/posts/123',
      'content': 'A federated reply',
    });
    expect(requests.every((request) => request.headers['authorization']?.startsWith('Bearer ') ?? false), isTrue);
    api.close();
  });

  test('rejects invalid remote actor and reply targets before sending a request', () async {
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async => http.Response('{}', 200)),
    );

    expect(
      () => api.setFederatedFollow(actorUrl: 'http://remote.example/users/a', following: true),
      throwsArgumentError,
    );
    expect(
      () => api.replyToFederatedPost(objectId: 'https://remote.example/posts/1', content: '   '),
      throwsArgumentError,
    );
    api.close();
  });

  test('preserves Main authorization and conflict status codes for Federation failures', () async {
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async => http.Response(
        jsonEncode({'error': 'Federation must be enabled on a public profile'}),
        409,
      )),
    );

    await expectLater(
      api.getFederationSettings(),
      throwsA(isA<BloggerPublishingException>().having((error) => error.statusCode, 'statusCode', 409)),
    );
    api.close();
  });



  test('reads Main Stories through the authenticated public Stories endpoint', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'stories': [{
            'id': 'story_123',
            'user_id': 'user-1',
            'body': 'A moment',
            'audience': 'public',
            'expires_at': '2026-12-29 12:00:00',
            'viewer_count': 2,
            'reaction_count': 1,
            'viewed': 0,
          }],
          'expiresInHours': 24,
        }), 200);
      }),
    );
    final response = await api.getStories(limit: 80);
    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/stories');
    expect(captured.url.queryParameters['limit'], '80');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(response['stories'].single['id'], 'story_123');
    expect(response['expiresInHours'], 24);
    api.close();
  });

  test('creates text or media Stories without allowing public Blogger media in follower-only Stories', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'created': true, 'story': {'id': 'story_123'}}), 201);
      }),
    );
    await api.createStory(body: 'A moment', audience: 'public');
    await api.createStory(
      body: '',
      audience: 'public',
      mediaAssetId: 'med_123456789012345678901234',
    );
    expect(requests.map((request) => request.url.path), ['/api/stories', '/api/stories']);
    final textBody = jsonDecode(requests[0].body) as Map<String, dynamic>;
    expect(textBody, {'body': 'A moment', 'audience': 'public'});
    final mediaBody = jsonDecode(requests[1].body) as Map<String, dynamic>;
    expect(mediaBody, {'audience': 'public', 'mediaAssetId': 'med_123456789012345678901234'});
    expect(
      () => api.createStory(
        body: '',
        audience: 'followers',
        mediaAssetId: 'med_123456789012345678901234',
      ),
      throwsArgumentError,
    );
    expect(requests.length, 2, reason: 'Invalid private media combinations must be rejected before network I/O.');
    api.close();
  });

  test('records views, reacts to Stories and deletes only validated Story identifiers', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
    );
    await api.recordStoryView('story_123');
    await api.reactToStory(storyId: 'story_123', reaction: 'heart');
    await api.deleteStory('story_123');
    expect(requests.map((request) => request.method), ['POST', 'POST', 'DELETE']);
    expect(requests.map((request) => request.url.path), [
      '/api/stories/view',
      '/api/stories/reaction',
      '/api/stories/story_123',
    ]);
    expect(jsonDecode(requests[0].body), {'storyId': 'story_123'});
    expect(jsonDecode(requests[1].body), {'storyId': 'story_123', 'reaction': 'heart'});
    expect(requests.every((request) => request.headers['authorization']?.startsWith('Bearer ') ?? false), isTrue);
    expect(() => api.reactToStory(storyId: 'story_123', reaction: 'unknown'), throwsArgumentError);
    expect(() => api.deleteStory('../unsafe'), throwsArgumentError);
    api.close();
  });



  test('reads private mute preferences and searches public members for mute management', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/mutes') {
          return http.Response(jsonEncode({
            'users': [{'id': 'member-2', 'display_name': 'Muted member'}],
            'keywords': [{'keyword': 'spoilers'}],
          }), 200);
        }
        return http.Response(jsonEncode({'members': [{'id': 'member-3', 'display_name': 'Search result'}]}), 200);
      }),
    );
    final preferences = await api.getMutePreferences();
    final members = await api.searchMembers('creator');
    expect(requests[0].url.path, '/api/mutes');
    expect(requests[0].headers['authorization'], startsWith('Bearer '));
    expect(preferences['users'].single['id'], 'member-2');
    expect(preferences['keywords'].single['keyword'], 'spoilers');
    expect(requests[1].url.path, '/api/members');
    expect(requests[1].url.queryParameters['q'], 'creator');
    expect(members['members'].single['id'], 'member-3');
    expect(() => api.searchMembers('x'), throwsArgumentError);
    api.close();
  });

  test('adds and removes account and keyword mutes with validated payloads', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'muted': request.method == 'POST'}), 200);
      }),
    );
    await api.setMutedMember(userId: 'member-2', muted: true);
    await api.setMutedMember(userId: 'member-2', muted: false);
    await api.setMutedKeyword(keyword: 'Spoilers', muted: true);
    await api.setMutedKeyword(keyword: 'Spoilers', muted: false);
    expect(requests.map((request) => request.method), ['POST', 'DELETE', 'POST', 'DELETE']);
    expect(requests.map((request) => request.url.path), [
      '/api/mutes', '/api/mutes', '/api/mutes/keywords', '/api/mutes/keywords',
    ]);
    expect(jsonDecode(requests[0].body), {'userId': 'member-2'});
    expect(jsonDecode(requests[2].body), {'keyword': 'spoilers'});
    expect(() => api.setMutedKeyword(keyword: 'x', muted: true), throwsArgumentError);
    expect(() => api.setMutedMember(userId: '', muted: true), throwsArgumentError);
    api.close();
  });

  test('routes Ask topics and question filters through the canonical Main Worker', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/topics') {
          return http.Response(jsonEncode({
            'topics': [
              {'key': 'kenya-tech', 'name': 'Kenya Tech', 'count': 12, 'following': true},
            ],
          }), 200);
        }
        return http.Response(jsonEncode({
          'questions': [
            {
              'id': 'question-1',
              'title': 'How can Kenyan founders improve product discovery?',
              'body': 'A practical discussion.',
              'topics': 'Kenya Tech,Startups',
              'answers': 4,
              'upvotes': 9,
              'created_at': '2026-12-29T10:00:00Z',
              'user_id': 'member-1',
              'username': 'builder',
              'display_name': 'Builder',
            },
          ],
          'hasMore': false,
          'nextCursor': null,
        }), 200);
      }),
    );

    final topics = await api.getKnowledgeTopics(query: 'Kenya', limit: 50);
    final questions = await api.getKnowledgeQuestions(status: 'unanswered', following: true, topicSlug: 'kenya-tech');
    expect(requests[0].url.path, '/api/topics');
    expect(requests[0].url.queryParameters['q'], 'Kenya');
    expect((topics['data']['items'] as List).single['slug'], 'kenya-tech');
    expect(requests[1].url.path, '/api/questions');
    expect(requests[1].url.queryParameters['sort'], 'unanswered');
    expect(requests[1].url.queryParameters['following'], 'true');
    expect(requests[1].url.queryParameters['topic'], 'kenya tech');
    final question = (questions['data']['items'] as List).single;
    expect(question['author']['display_name'], 'Builder');
    expect(question['topics'].length, 2);
    api.close();
  });

  test('publishes a public Ask question with an idempotency key through Main', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'created': true,
          'question': {'id': 'question-2', 'title': 'How do I build a resilient community?'},
        }), 201);
      }),
    );
    final result = await api.createKnowledgeQuestion(
      title: 'How do I build a resilient community?',
      body: 'Share practical approaches and lessons.',
      topicSlugs: ['community-building'],
      idempotencyKey: 'ask-mobile-test-001',
    );
    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/questions');
    expect(captured.headers['idempotency-key'], 'ask-mobile-test-001');
    expect(jsonDecode(captured.body)['topics'], 'community building');
    expect(result['data']['id'], 'question-2');
    await expectLater(
      api.createKnowledgeQuestion(
        title: 'Private question',
        visibility: 'private',
        idempotencyKey: 'ask-mobile-test-002',
      ),
      throwsStateError,
    );
    api.close();
  });

  test('uses canonical Main curation routes for lists and starter packs', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'lists': [], 'packs': [], 'followed': 2, 'followedFeeds': 1}), 200);
      }),
    );
    await api.getCuration();
    await api.getCustomFeeds();
    await api.createCurationList(name: 'Kenya builders', description: 'People building useful things', visibility: 'public');
    await api.setCurationListMember(listId: 'list-1', userId: 'member-2', included: true);
    await api.setCurationListMember(listId: 'list-1', userId: 'member-2', included: false);
    await api.deleteCurationList('list-1');
    await api.createCurationStarterPack(name: 'East African creators', memberIds: ['member-2', 'member-3']);
    final followed = await api.followCurationStarterPack('pack-1');
    await api.deleteCurationStarterPack('pack-1');
    expect(requests.map((request) => request.url.path), [
      '/api/curation',
      '/api/custom-feeds',
      '/api/lists',
      '/api/lists/list-1/members',
      '/api/lists/list-1/members',
      '/api/lists/list-1',
      '/api/starter-packs',
      '/api/starter-packs/pack-1/follow',
      '/api/starter-packs/pack-1',
    ]);
    expect(requests[2].method, 'POST');
    expect(requests[4].method, 'DELETE');
    expect(jsonDecode(requests[6].body)['memberIds'], ['member-2', 'member-3']);
    expect(followed['followed'], 2);
    api.close();
  });


  test('replays a lost definitive Blogger rejection receipt before resuming the same publication key', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/posts/direct-provider-failure') {
          return http.Response(jsonEncode({
            'recorded': true,
            'publishStatus': 'failed',
            'route': 'direct',
            'failureStage': 'provider',
            'upstreamStatus': 429,
          }), 200);
        }
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({
            'error': 'Controlled request stopped after the receipt replay.',
          }), 400);
        }
        return http.Response(jsonEncode({'error': 'unexpected route'}), 500);
      }),
    );

    var recoveredReceiptCleared = false;
    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Recover provider rejection',
        content: '<p>Exact original body</p>',
        idempotencyKey: 'same-operation-key-123456789',
        pendingProviderFailureStatus: 429,
        pendingProviderFailureAttemptId: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
        onProviderFailureReceiptRecovered: () async {
          recoveredReceiptCleared = true;
        },
      ),
      throwsA(isA<BloggerPublishingException>()),
    );

    expect(recoveredReceiptCleared, isTrue,
        reason: 'the durable old rejection must be cleared before another provider attempt');
    expect(requests.map((request) => request.url.path), [
      '/api/posts/direct-provider-failure',
      '/api/posts',
    ]);
    expect(requests.first.headers['idempotency-key'], 'same-operation-key-123456789');
    expect(jsonDecode(requests.first.body), {
      'blogId': '12345678901',
      'idempotencyKey': 'same-operation-key-123456789',
      'providerStatus': 429,
      'providerAttemptId': 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
      'providerErrorCode': 'provider_rejected',
    });
    expect(requests.last.headers['idempotency-key'], 'same-operation-key-123456789');
    api.close();
  });

  test('rejects a stale persisted rejection receipt when Main says a newer provider attempt owns the key', () async {
    final requests = <http.Request>[];
    var recoveredReceiptCleared = false;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/posts/direct-provider-failure') {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          expect(payload['providerAttemptId'], 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB');
          return http.Response(jsonEncode({
            'error': 'This rejection belongs to an earlier provider attempt.',
            'recorded': false,
            'publishStatus': 'unknown',
            'code': 'PROVIDER_ATTEMPT_MISMATCH',
          }), 409);
        }
        if (request.url.path == '/api/posts') {
          return http.Response(jsonEncode({'error': 'controlled stop after stale receipt was cleared'}), 400);
        }
        return http.Response(jsonEncode({'error': 'unexpected route'}), 500);
      }),
    );

    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Do not replay an old rejection',
        content: '<p>Exact original body</p>',
        idempotencyKey: 'same-operation-key-123456',
        pendingProviderFailureStatus: 429,
        pendingProviderFailureAttemptId: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
        onProviderFailureReceiptRecovered: () async {
          recoveredReceiptCleared = true;
        },
      ),
      throwsA(isA<BloggerPublishingException>()),
    );

    expect(recoveredReceiptCleared, isTrue,
        reason: 'Main explicitly identified the receipt as stale; clear it before resuming the current claim');
    expect(requests.map((request) => request.url.path), [
      '/api/posts/direct-provider-failure',
      '/api/posts',
    ]);
    api.close();
  });

  test('keeps the definitive provider status and blocks retry when Main cannot acknowledge the failure receipt', () async {
    final requests = <http.Request>[];
    var recoveredReceiptCleared = false;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({'error': 'Main receipt store temporarily unavailable'}),
          request.url.path == '/api/posts/direct-provider-failure' ? 503 : 500,
        );
      }),
    );

    await expectLater(
      api.publishBloggerPost(
        blogId: '12345678901',
        title: 'Recover provider rejection',
        content: '<p>Exact original body</p>',
        idempotencyKey: 'same-operation-key-123456789',
        pendingProviderFailureStatus: 429,
        pendingProviderFailureAttemptId: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
        onProviderFailureReceiptRecovered: () async {
          recoveredReceiptCleared = true;
        },
      ),
      throwsA(
        isA<BloggerPublishingException>()
            .having((error) => error.providerStatus, 'providerStatus', 429)
            .having((error) => error.failureStage, 'failureStage', 'direct_provider_failure_receipt')
            .having((error) => error.publishStatus, 'publishStatus', 'unknown'),
      ),
    );

    expect(recoveredReceiptCleared, isFalse);
    expect(requests.map((request) => request.url.path), [
      '/api/posts/direct-provider-failure',
    ], reason: 'do not re-admit or call Blogger until Main acknowledges the old rejection');
    api.close();
  });


}
