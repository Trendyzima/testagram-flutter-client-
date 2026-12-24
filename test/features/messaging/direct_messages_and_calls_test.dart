import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/core/main_api_client.dart';
import 'package:testagram/features/messaging/conversation_screen.dart';
import 'package:testagram/features/messaging/direct_messages_screen.dart';

class _MessagingBackendApi extends BackendApi {
  _MessagingBackendApi()
      : super(
          baseUri: Uri.parse('https://api.testagram.invalid'),
          getAccessToken: ({bool forceRefresh = false}) async => 'test-token',
          client: MockClient((request) async => http.Response('{}', 404)),
        );

  @override
  Future<Map<String, dynamic>> getMyProfile() async =>
      {'data': {'id': 'my-user-id'}};
}

MainApiClient _mainApi(
  BackendApi api, {
  List<Map<String, dynamic>> conversations = const [],
  List<Map<String, dynamic>> messages = const [],
}) {
  return MainApiClient(
    api: api,
    client: MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/messages');
      if (request.url.queryParameters.containsKey('with')) {
        expect(request.url.queryParameters['with'], 'peer-user-id');
        return http.Response(jsonEncode({'ok': true, 'data': {'messages': messages}}), 200);
      }
      return http.Response(jsonEncode({
        'ok': true,
        'data': {'conversations': conversations, 'unread': 2},
      }), 200);
    }),
  );
}

void main() {
  testWidgets('direct messages page loads peer-keyed Main conversation rows', (tester) async {
    final api = _MessagingBackendApi();
    final mainApi = _mainApi(api, conversations: [{
      'id': 'latest-message-id',
      'user_id': 'peer-user-id',
      'display_name': 'Peer Name',
      'unread_count': 2,
      'created_at': '2026-11-25T10:30:00Z',
      'latest_message': {
        'id': 'message-preview-1',
        'sender_id': 'peer-user-id',
        'created_at': '2026-11-25T10:30:00Z',
        'ciphertext': 'opaque-ciphertext',
        'e2ee_enabled': true,
      },
    }]);

    await tester.pumpWidget(MaterialApp(
      home: DirectMessagesScreen(api: api, mainApiClient: mainApi),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('Peer Name'), findsOneWidget);
    expect(find.text('Encrypted message'), findsNothing);
    expect(find.text('opaque-ciphertext'), findsNothing);
    expect(find.textContaining('Open conversation'), findsOneWidget);
    expect(find.textContaining('Updated '), findsOneWidget);
    mainApi.close();
    api.close();
  });

  testWidgets('new direct message remains disabled until Main E2EE is ready', (tester) async {
    final api = _MessagingBackendApi();
    final mainApi = _mainApi(api);

    await tester.pumpWidget(MaterialApp(
      home: DirectMessagesScreen(api: api, mainApiClient: mainApi),
    ));
    await tester.pumpAndSettle();

    final buttonFinder = find.ancestor(
      of: find.byIcon(Icons.lock_outline),
      matching: find.byType(IconButton),
    );
    final button = tester.widget<IconButton>(buttonFinder);
    expect(button.onPressed, isNull);
    expect(find.textContaining('New conversations and secure sending remain paused'), findsOneWidget);
    mainApi.close();
    api.close();
  });

  testWidgets('conversation reads Main metadata but never renders ciphertext or legacy plaintext', (tester) async {
    final api = _MessagingBackendApi();
    final mainApi = _mainApi(api, messages: [{
      'id': '11111111-1111-4111-8111-111111111111',
      'sender_id': 'peer-user-id',
      'recipient_id': 'my-user-id',
      'body': 'THIS LEGACY PLAINTEXT MUST NEVER BE SHOWN',
      'ciphertext': 'opaque-ciphertext-never-render-this',
      'nonce': 'opaque-nonce',
      'created_at': '2026-11-22T10:00:00Z',
    }]);

    await tester.pumpWidget(MaterialApp(
      home: ConversationScreen(
        api: api,
        mainApiClient: mainApi,
        conversationId: 'peer-user-id',
        title: 'Peer Name',
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Message unavailable'), findsOneWidget);
    expect(find.text('THIS LEGACY PLAINTEXT MUST NEVER BE SHOWN'), findsNothing);
    expect(find.text('opaque-ciphertext-never-render-this'), findsNothing);
    expect(find.textContaining('Secure message composition is paused'), findsOneWidget);
    expect(find.text('React'), findsNothing);
    expect(find.byTooltip('Voice or video call'), findsNothing);
    mainApi.close();
    api.close();
  });
}
