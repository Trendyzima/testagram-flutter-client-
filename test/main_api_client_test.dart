import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/core/main_api_client.dart';

BackendApi _backendApi() => BackendApi(
  baseUri: Uri.parse('https://api.blueski.top'),
  getAccessToken: ({bool forceRefresh = false}) async => 'main-session-token',
  client: MockClient((request) async => http.Response('{}', 200)),
);

void main() {
  test('maps Main conversation summaries to peer-keyed inbox rows', () async {
    late http.Request captured;
    final api = _backendApi();
    final client = MainApiClient(
      api: api,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'data': {
            'conversations': [{
              'id': 'latest-message-id',
              'user_id': 'peer-user-id',
              'display_name': 'Peer Member',
              'unread_count': 3,
              'created_at': '2026-12-24T10:00:00Z',
            }],
            'unread': 3,
          },
        }), 200);
      }),
    );

    final response = await client.listConversations();
    final data = response['data'] as Map;
    final item = (data['items'] as List).single as Map;

    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/messages');
    expect(captured.headers['authorization'], 'Bearer main-session-token');
    expect(item['id'], 'peer-user-id');
    expect(item['title'], 'Peer Member');
    expect(item['kind'], 'direct');
    expect(item['unread_count'], 3);
    expect(data['unread'], 3);

    client.close();
    api.close();
  });

  test('refreshes the Testagram session once after Main returns 401', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async =>
          forceRefresh ? 'refreshed-session-token' : 'expired-session-token',
      client: MockClient((request) async => http.Response('{}', 200)),
    );
    final client = MainApiClient(
      api: api,
      client: MockClient((request) async {
        requests.add(request);
        if (requests.length == 1) {
          return http.Response(jsonEncode({
            'error': 'Session expired',
            'code': 'UNAUTHORIZED',
          }), 401);
        }
        return http.Response(jsonEncode({
          'ok': true,
          'data': {'conversations': [], 'unread': 0},
        }), 200);
      }),
    );

    await client.listConversations();
    expect(requests, hasLength(2));
    expect(requests[0].headers['authorization'], 'Bearer expired-session-token');
    expect(requests[1].headers['authorization'], 'Bearer refreshed-session-token');

    client.close();
    api.close();
  });

  test('loads scoped message metadata by peer ID', () async {
    late http.Request captured;
    final api = _backendApi();
    final client = MainApiClient(
      api: api,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'data': {
            'messages': [{
              'id': 'message-1',
              'sender_id': 'peer-user-id',
              'recipient_id': 'my-user-id',
              'created_at': '2026-12-24T10:00:00Z',
              'read_at': null,
            }],
          },
        }), 200);
      }),
    );

    final response = await client.listMessages('peer-user-id');
    final data = response['data'] as Map;

    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/messages');
    expect(captured.url.queryParameters, {'with': 'peer-user-id'});
    expect((data['items'] as List).single['sender_id'], 'peer-user-id');

    client.close();
    api.close();
  });

  test('resolves an exact discoverable handle through Main people search', () async {
    late http.Request captured;
    final api = _backendApi();
    final client = MainApiClient(
      api: api,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'ok': true,
          'data': {
            'people': [
              {'id': 'prefix-match', 'username': 'member_one_extra'},
              {'id': 'exact-match', 'username': 'Member_One', 'display_name': 'Member One'},
            ],
          },
        }), 200);
      }),
    );

    final response = await client.resolveProfileUsername('@member_one');

    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/search');
    expect(captured.url.queryParameters, {'q': 'member_one', 'kind': 'people', 'limit': '20'});
    expect((response['data'] as Map)['id'], 'exact-match');

    client.close();
    api.close();
  });

  test('does not resolve partial matches or private profiles omitted by Main', () async {
    final api = _backendApi();
    final client = MainApiClient(
      api: api,
      client: MockClient((request) async => http.Response(jsonEncode({
        'ok': true,
        'data': {
          'people': [{'id': 'prefix-match', 'username': 'member_one_extra'}],
        },
      }), 200)),
    );

    await expectLater(
      client.resolveProfileUsername('member_one'),
      throwsA(isA<BackendApiException>()
        .having((error) => error.statusCode, 'statusCode', 404)
        .having((error) => error.code, 'code', 'PROFILE_NOT_FOUND')),
    );

    client.close();
    api.close();
  });

  test('surfaces Main E2EE_NOT_READY code for encrypted message writes', () async {
    final api = _backendApi();
    final client = MainApiClient(
      api: api,
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/messages');
        expect(jsonDecode(request.body)['ciphertext'], 'ciphertext-only');
        return http.Response(jsonEncode({
          'error': 'End-to-end encrypted messaging is not ready.',
          'code': 'E2EE_NOT_READY',
        }), 503);
      }),
    );

    await expectLater(
      client.sendEncryptedMessage(
        peerUserId: 'peer-user-id',
        ciphertext: 'ciphertext-only',
        nonce: 'nonce-only',
        clientMessageId: 'client-message-1',
        epoch: 1,
      ),
      throwsA(isA<BackendApiException>()
        .having((error) => error.statusCode, 'statusCode', 503)
        .having((error) => error.code, 'code', 'E2EE_NOT_READY')),
    );

    client.close();
    api.close();
  });
}
