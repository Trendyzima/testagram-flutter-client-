import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/core/main_api_client.dart';
import 'package:testagram/features/messaging/inbox_screen.dart';
import 'package:testagram/features/messaging/conversation_screen.dart';
import 'package:testagram/features/calls/calls_screen.dart';

BackendApi _api(http.Client client) => BackendApi(
  baseUri: Uri.parse('https://api.testagram.site'),
  getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
  client: client,
);

void main() {

  test('Audio Space Super Chat enforces the Backend UTF-8 message byte limit', () {
    final api = _api(MockClient((request) async {
      fail('Invalid UTF-8 message must be rejected before any Backend request');
    }));
    expect(
      () => api.sendAudioSpaceSuperchat(
        spaceId: '22222222-2222-4222-8222-222222222222',
        message: List.filled(71, '😀').join(),
        amount: '100.00',
        idempotencyKey: '0123456789abcdef',
      ),
      throwsArgumentError,
    );
    api.close();
  });

  testWidgets('inbox lists Main conversations without exposing ciphertext previews', (tester) async {
    final api = _api(MockClient((request) async => http.Response('{}', 404)));
    final mainApi = MainApiClient(api: api, client: MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/messages');
      return http.Response(jsonEncode({
        'ok': true,
        'data': {
          'conversations': [{
            'id': 'message-1',
            'user_id': 'peer-user-id',
            'display_name': 'Member One',
            'unread_count': 2,
            'created_at': '2026-11-25T09:41:00Z',
          }],
          'unread': 2,
        },
      }), 200);
    }));

    await tester.pumpWidget(MaterialApp(home: InboxScreen(api: api, mainApiClient: mainApi)));
    await tester.pumpAndSettle();

    expect(find.text('Member One'), findsOneWidget);
    expect(find.textContaining('Open conversation'), findsOneWidget);
    expect(find.textContaining('Encrypted message'), findsNothing);
    expect(find.textContaining('Updated '), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    mainApi.close();
    api.close();
  });

  testWidgets('conversation reads Main metadata and keeps E2EE sending locked', (tester) async {
    final api = _api(MockClient((request) async => http.Response('{}', 404)));
    final mainApi = MainApiClient(api: api, client: MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/messages');
      expect(request.url.queryParameters, {'with': 'peer-user-id'});
      return http.Response(jsonEncode({
        'ok': true,
        'data': {
          'messages': [{
            'id': '11111111-1111-4111-8111-111111111111',
            'sender_id': 'peer-user-id',
            'recipient_id': 'my-user-id',
            'body': 'legacy plaintext must never render',
            'ciphertext': 'opaque-ciphertext',
            'nonce': 'opaque-nonce',
            'created_at': '2026-11-22T10:00:00Z',
          }],
        },
      }), 200);
    }));

    await tester.pumpWidget(MaterialApp(home: ConversationScreen(
      api: api,
      mainApiClient: mainApi,
      conversation: {'id': 'peer-user-id', 'kind': 'direct'},
    )));
    await tester.pumpAndSettle();

    expect(find.text('Message unavailable'), findsOneWidget);
    expect(find.textContaining('Encrypted payload'), findsNothing);
    expect(find.text('opaque-ciphertext'), findsNothing);
    expect(find.text('legacy plaintext must never render'), findsNothing);
    expect(find.textContaining('Secure sending is locked'), findsOneWidget);
    expect(find.text('React'), findsNothing);
    expect(find.byTooltip('Voice or video call'), findsNothing);
    mainApi.close();
    api.close();
  });

  testWidgets('calls page reports unavailable until native signaling is migrated', (tester) async {
    final api = _api(MockClient((request) async {
      fail('Calls screen must not invoke a legacy capability endpoint.');
    }));

    await tester.pumpWidget(MaterialApp(home: CallsScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Calling is not available yet'), findsOneWidget);
    expect(find.textContaining('does not expose call signaling'), findsOneWidget);
    api.close();
  });
}
