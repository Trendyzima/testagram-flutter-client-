import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/direct_blogger_publisher.dart';

class _IdentityProvider implements DirectBloggerIdentityProvider {
  _IdentityProvider(this.credentials);
  final DirectBloggerCredentials credentials;
  String? expectedSubject;
  String? expectedEmail;
  String? expectedClientId;

  @override
  Future<DirectBloggerCredentials> authorize({
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required String googleServerClientId,
  }) async {
    expectedSubject = expectedGoogleSubject;
    expectedEmail = expectedGoogleEmail;
    expectedClientId = googleServerClientId;
    return credentials;
  }
}

void main() {
  const credentials = DirectBloggerCredentials(
    accessToken: 'short-lived-google-access-token',
    googleSubject: 'google-subject-123',
    googleEmail: 'creator@example.test',
  );

  test('rejects an invalid Main-provided OAuth audience before Google authorization', () async {
    final identity = _IdentityProvider(credentials);
    final client = MockClient((request) async => http.Response('{}', 200));
    final publisher = DirectBloggerPublisher(identityProvider: identity, client: client);

    await expectLater(
      publisher.publish(
        blogId: '12345678901',
        title: 'Post',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
        googleServerClientId: 'not-a-google-oauth-client-id',
        beforeInsert: () async => true,
        recordProviderFailure: (_) async {},
      ),
      throwsA(isA<DirectBloggerPublishException>()),
    );
    expect(identity.expectedSubject, isNull);
    client.close();
  });

  test('direct route reconciles an existing shared operation key without inserting', () async {
    var insertCalls = 0;
    final identity = _IdentityProvider(credentials);
    final client = MockClient((request) async {
      expect(request.url.host, 'www.googleapis.com');
      expect(request.headers['authorization'], 'Bearer short-lived-google-access-token');
      if (request.method != 'GET') {
        insertCalls++;
        return http.Response(jsonEncode({'id': 'unexpected-insert'}), 200);
      }
      expect(request.url.queryParametersAll['status'], ['LIVE', 'DRAFT', 'SCHEDULED']);
      return http.Response(jsonEncode({
        'items': [{
          'id': '123456789012345',
          'url': 'https://owner.blogspot.com/2027/01/existing.html',
          'title': 'Existing post',
          'blog': {'id': '12345678901'},
          'customMetaData': jsonEncode({'blueskiPublishKey': 'same-operation-key-123456789'}),
        }],
      }), 200);
    });
    final publisher = DirectBloggerPublisher(identityProvider: identity, client: client);

    final result = await publisher.publish(
      blogId: '12345678901',
      title: 'Existing post',
      content: '<p>Body</p>',
      labels: const ['test'],
      idempotencyKey: 'same-operation-key-123456789',
      publishMarker: 'tgpub_12345678901234567890123456789012',
      expectedGoogleSubject: 'google-subject-123',
      expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async => true,
        recordProviderFailure: (_) async {},
    );

    expect(result['publishStatus'], 'succeeded');
    expect(result['duplicate'], isTrue);
    expect((result['post'] as Map)['id'], '123456789012345');
    expect(insertCalls, 0);
    expect(identity.expectedSubject, 'google-subject-123');
    expect(identity.expectedEmail, 'creator@example.test');
    expect(identity.expectedClientId, '123456789-test.apps.googleusercontent.com');
    client.close();
  });

  test('direct route inserts once with the same Blogger custom metadata key', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'items': []}), 200);
      }
      expect(request.method, 'POST');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final metadata = jsonDecode(body['customMetaData'] as String) as Map<String, dynamic>;
      expect(metadata['blueskiPublishKey'], 'same-operation-key-123456789');
      expect(metadata['blueskiPublisher'], 'blueski-direct-v1');
      expect(body['blog'], {'id': '12345678901'});
      expect(body['labels'], ['test', 'tgpub_12345678901234567890123456789012']);
      return http.Response(jsonEncode({
        'id': '123456789012346',
        'url': 'https://owner.blogspot.com/2027/01/new.html',
        'title': 'New post',
        'blog': {'id': '12345678901'},
      }), 200);
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    final result = await publisher.publish(
      blogId: '12345678901',
      title: 'New post',
      content: '<p>Body</p>',
      labels: const ['test'],
      idempotencyKey: 'same-operation-key-123456789',
      publishMarker: 'tgpub_12345678901234567890123456789012',
      expectedGoogleSubject: 'google-subject-123',
      expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async => true,
        recordProviderFailure: (_) async {},
    );

    expect(calls, 2);
    expect(result['publishStatus'], 'succeeded');
    expect(result['route'], 'direct');
    expect(result['duplicate'], isFalse);
    expect((result['post'] as Map)['id'], '123456789012346');
    client.close();
  });

  test('reconciles an accepted Blogger insert whose response is lost without inserting twice', () async {
    var acceptedByBlogger = false;
    var insertCalls = 0;
    var providerClaims = 0;
    final existingPost = {
      'id': '123456789012347',
      'url': 'https://owner.blogspot.com/2027/01/accepted-before-timeout.html',
      'title': 'Accepted before timeout',
      'blog': {'id': '12345678901'},
      'labels': ['tgpub_12345678901234567890123456789012'],
    };
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'items': acceptedByBlogger ? [existingPost] : []}),
          200,
        );
      }
      insertCalls++;
      acceptedByBlogger = true;
      // Model Blogger accepting the write while the response is lost in transit.
      throw TimeoutException('connection lost after provider acceptance');
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    Future<Map<String, dynamic>> publishAgain() => publisher.publish(
          blogId: '12345678901',
          title: 'Accepted before timeout',
          content: '<p>Body</p>',
          labels: const [],
          idempotencyKey: 'same-operation-key-123456789',
          publishMarker: 'tgpub_12345678901234567890123456789012',
          expectedGoogleSubject: 'google-subject-123',
          expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
          beforeInsert: () async {
            providerClaims++;
            return true;
          },
          recordProviderFailure: (_) async {},
        );

    await expectLater(
      publishAgain(),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.publishStatus, 'publishStatus', 'unknown')),
    );

    final recovered = await publishAgain();
    expect(recovered['publishStatus'], 'succeeded');
    expect(recovered['duplicate'], isTrue);
    expect((recovered['post'] as Map)['id'], '123456789012347');
    expect(insertCalls, 1,
        reason: 'the accepted Blogger write must never be repeated after a lost response');
    expect(providerClaims, 1,
        reason: 'the recovered existing post must be reconciled before another provider claim');
    client.close();
  });

  test('delayed Blogger visibility after an accepted insert cannot trigger a second provider write', () async {
    var insertAccepted = false;
    var visibilityRecovered = false;
    var insertCalls = 0;
    var providerClaims = 0;
    final existingPost = {
      'id': '123456789012348',
      'url': 'https://owner.blogspot.com/2027/01/delayed-visibility.html',
      'title': 'Delayed visibility',
      'blog': {'id': '12345678901'},
      'customMetaData': jsonEncode({
        'blueskiPublishKey': 'same-operation-key-123456789',
        'blueskiPublisher': 'blueski-direct-v1',
      }),
    };
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        expect(request.url.queryParameters['labels'],
            'tgpub_12345678901234567890123456789012');
        // Blogger accepted the first insert, but its list/read surface has not
        // indexed it yet. Later, the documented labels marker becomes visible.
        return http.Response(
          jsonEncode({
            'items': insertAccepted && visibilityRecovered ? [existingPost] : [],
          }),
          200,
        );
      }
      insertCalls++;
      insertAccepted = true;
      throw TimeoutException('Blogger accepted the insert but the response was lost');
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    Future<void> retry({required bool claimGranted}) async {
      await publisher.publish(
        blogId: '12345678901',
        title: 'Delayed visibility',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async {
          providerClaims++;
          return claimGranted;
        },
        recordProviderFailure: (_) async {},
      );
    }

    await expectLater(
      retry(claimGranted: true),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.publishStatus, 'publishStatus', 'unknown')),
    );

    // The provider list is stale. Main's durable provider-started claim must
    // still reject another insert even though preflight finds no matching post.
    await expectLater(
      retry(claimGranted: false),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.publishStatus, 'publishStatus', 'unknown')
          .having((error) => error.statusCode, 'statusCode', 409)),
    );
    expect(insertCalls, 1,
        reason: 'an empty but stale Blogger list must never authorize a second insert');
    expect(providerClaims, 2,
        reason: 'the retry must ask Main for a new claim, which must reject it');

    visibilityRecovered = true;
    final recovered = await publisher.publish(
      blogId: '12345678901',
      title: 'Delayed visibility',
      content: '<p>Body</p>',
      labels: const [],
      idempotencyKey: 'same-operation-key-123456789',
      publishMarker: 'tgpub_12345678901234567890123456789012',
      expectedGoogleSubject: 'google-subject-123',
      expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
      beforeInsert: () async {
        providerClaims++;
        return false;
      },
      recordProviderFailure: (_) async {},
    );
    expect(recovered['publishStatus'], 'succeeded');
    expect(recovered['duplicate'], isTrue);
    expect((recovered['post'] as Map)['id'], '123456789012348');
    expect(insertCalls, 1);
    expect(providerClaims, 2,
        reason: 'once the accepted post is visible, reconcile it before asking Main for another claim');
    client.close();
  });

  test('transient Blogger preflight failure after an ambiguous insert never requests another provider claim', () async {
    var listCalls = 0;
    var insertCalls = 0;
    var providerClaims = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        listCalls++;
        if (listCalls == 1) {
          return http.Response(jsonEncode({'items': []}), 200);
        }
        return http.Response('Blogger read temporarily unavailable', 503);
      }
      insertCalls++;
      throw TimeoutException('insert response lost after possible acceptance');
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    Future<Map<String, dynamic>> publish() => publisher.publish(
          blogId: '12345678901',
          title: 'Ambiguous preflight recovery',
          content: '<p>Body</p>',
          labels: const [],
          idempotencyKey: 'same-operation-key-123456789',
          publishMarker: 'tgpub_12345678901234567890123456789012',
          expectedGoogleSubject: 'google-subject-123',
          expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
          beforeInsert: () async {
            providerClaims++;
            return true;
          },
          recordProviderFailure: (_) async {},
        );

    await expectLater(
      publish(),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.publishStatus, 'publishStatus', 'unknown')),
    );
    await expectLater(
      publish(),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.statusCode, 'statusCode', 503)
          .having((error) => error.publishStatus, 'publishStatus', 'unknown')),
    );

    expect(listCalls, 2);
    expect(insertCalls, 1,
        reason: 'a failed duplicate scan after an ambiguous insert cannot authorize another POST');
    expect(providerClaims, 1,
        reason: 'preflight failure must stop before asking Main for a fresh provider claim');
    client.close();
  });

  test('direct route stops on shared Blogger provider quota without retrying', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response(jsonEncode({'error': {'message': 'quota exceeded'}}), 429);
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    await expectLater(
      publisher.publish(
        blogId: '12345678901',
        title: 'Post',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async => true,
        recordProviderFailure: (_) async {},
      ),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.statusCode, 'statusCode', 429)
          .having((error) => error.publishStatus, 'publishStatus', 'failed')),
    );
    expect(calls, 1);
    client.close();
  });

  test('records a non-JSON Blogger provider 429 as a definitive shared-quota rejection', () async {
    var providerFailureStatus = 0;
    var insertCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'items': []}), 200);
      }
      insertCalls++;
      return http.Response('quota temporarily exceeded', 429);
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    await expectLater(
      publisher.publish(
        blogId: '12345678901',
        title: 'Provider limited',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async => true,
        recordProviderFailure: (status) async {
          providerFailureStatus = status;
        },
      ),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.statusCode, 'statusCode', 429)
          .having((error) => error.publishStatus, 'publishStatus', 'failed')),
    );
    expect(insertCalls, 1);
    expect(providerFailureStatus, 429);
    client.close();
  });

  test('non-JSON Blogger preflight quota response stops before provider claim', () async {
    var providerClaimed = false;
    var insertCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response('quota temporarily exceeded', 429);
      }
      insertCalls++;
      return http.Response(jsonEncode({'id': 'unexpected'}), 200);
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    await expectLater(
      publisher.publish(
        blogId: '12345678901',
        title: 'Provider limited during preflight',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async {
          providerClaimed = true;
          return true;
        },
        recordProviderFailure: (_) async {},
      ),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.statusCode, 'statusCode', 429)
          .having((error) => error.publishStatus, 'publishStatus', 'failed')),
    );
    expect(providerClaimed, isFalse,
        reason: 'a Blogger quota rejection during duplicate preflight must not claim an insert');
    expect(insertCalls, 0);
    client.close();
  });

  test('direct route fails closed when the complete duplicate scan exceeds its bound', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response(jsonEncode({
        'items': [],
        'nextPageToken': 'next-page',
      }), 200);
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    await expectLater(
      publisher.publish(
        blogId: '12345678901',
        title: 'Post',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async => true,
        recordProviderFailure: (_) async {},
      ),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.publishStatus, 'publishStatus', 'unknown')),
    );
    expect(calls, 100);
    client.close();
  });
  test('direct route stops before Blogger insert when Main provider claim is denied', () async {
    var insertCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'items': []}), 200);
      }
      insertCalls++;
      return http.Response(jsonEncode({'id': 'unexpected'}), 200);
    });
    final publisher = DirectBloggerPublisher(
      identityProvider: _IdentityProvider(credentials),
      client: client,
    );

    await expectLater(
      publisher.publish(
        blogId: '12345678901',
        title: 'Post',
        content: '<p>Body</p>',
        labels: const [],
        idempotencyKey: 'same-operation-key-123456789',
        publishMarker: 'tgpub_12345678901234567890123456789012',
        expectedGoogleSubject: 'google-subject-123',
        expectedGoogleEmail: 'creator@example.test',
      googleServerClientId: '123456789-test.apps.googleusercontent.com',
        beforeInsert: () async => false,
        recordProviderFailure: (_) async {},
      ),
      throwsA(isA<DirectBloggerPublishException>()
          .having((error) => error.statusCode, 'statusCode', 409)),
    );
    expect(insertCalls, 0);
    client.close();
  });


}
