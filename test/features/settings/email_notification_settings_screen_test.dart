import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/settings/email_notification_settings_screen.dart';

void main() {
  testWidgets('asks before social emails and saves only the selected consent',
      (tester) async {
    final writes = <Map<String, dynamic>>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-access-token',
      client: MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/api/me/notification-preferences') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'push_social_enabled': true,
              'push_wallet_enabled': false,
              'push_messages_enabled': true,
              'push_commerce_enabled': true,
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        if (request.method == 'GET') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'new_follower_email_enabled': false,
              'new_post_email_enabled': false,
              'consent_prompt_required': true,
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        writes.add(body);
        return http.Response(jsonEncode({
          'ok': true,
          'data': {
            'new_follower_email_enabled': body['new_follower_email_enabled'],
            'new_post_email_enabled': body['new_post_email_enabled'],
            'consent_prompt_required': false,
          },
        }), 200, headers: {'content-type': 'application/json'});
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: EmailNotificationSettingsScreen(api: api),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Choose your email updates'), findsOneWidget);
    expect(find.textContaining('Nothing is emailed until you choose the categories and save your consent.'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
    expect(find.text('Choose settings'), findsOneWidget);

    await tester.tap(find.text('Choose settings'));
    await tester.pumpAndSettle();

    expect(find.text('When someone follows me'), findsOneWidget);
    expect(find.text('New posts from people I follow'), findsOneWidget);

    await tester.tap(find.text('When someone follows me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save my choices'));
    await tester.pumpAndSettle();

    expect(writes, hasLength(1));
    expect(writes.single['new_follower_email_enabled'], isTrue);
    expect(writes.single['new_post_email_enabled'], isFalse);
    expect(find.text('Your email preferences have been saved.'), findsOneWidget);
  });

  testWidgets('Not now records no consent and leaves both email categories off',
      (tester) async {
    final writes = <Map<String, dynamic>>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-access-token',
      client: MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/api/me/notification-preferences') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'push_social_enabled': true,
              'push_wallet_enabled': false,
              'push_messages_enabled': true,
              'push_commerce_enabled': true,
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        if (request.method == 'GET') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'new_follower_email_enabled': false,
              'new_post_email_enabled': false,
              'consent_prompt_required': true,
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        writes.add(body);
        return http.Response(jsonEncode({
          'ok': true,
          'data': {
            'new_follower_email_enabled': false,
            'new_post_email_enabled': false,
            'consent_prompt_required': false,
          },
        }), 200, headers: {'content-type': 'application/json'});
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: EmailNotificationSettingsScreen(api: api),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    expect(writes, hasLength(1));
    expect(writes.single['new_follower_email_enabled'], isFalse);
    expect(writes.single['new_post_email_enabled'], isFalse);
    expect(find.text('Email updates remain off. You can change this any time.'), findsOneWidget);
  });

  testWidgets('does not assume push preferences are enabled when the read fails',
      (tester) async {
    var pushAvailable = false;
    var pushWrites = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-access-token',
      client: MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/api/me/notification-preferences') {
          if (!pushAvailable) {
            return http.Response('unavailable', 503);
          }
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'push_social_enabled': true,
              'push_wallet_enabled': false,
              'push_messages_enabled': true,
              'push_commerce_enabled': false,
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        if (request.method == 'GET') {
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'new_follower_email_enabled': false,
              'new_post_email_enabled': false,
              'consent_prompt_required': false,
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        if (request.method == 'PUT' &&
            request.url.path == '/api/me/notification-preferences') {
          pushWrites++;
          if (pushWrites == 1) {
            return http.Response('temporarily unavailable', 503);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({
            'ok': true,
            'data': {
              'push_social_enabled': body['push_social_enabled'],
              'push_wallet_enabled': body['push_wallet_enabled'],
              'push_messages_enabled': body['push_messages_enabled'],
              'push_commerce_enabled': body['push_commerce_enabled'],
            },
          }), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({
          'ok': true,
          'data': {
            'new_follower_email_enabled': false,
            'new_post_email_enabled': false,
            'consent_prompt_required': false,
          },
        }), 200, headers: {'content-type': 'application/json'});
      }),
    );

    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: EmailNotificationSettingsScreen(api: api, skipInitialPrompt: true),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Push notification preferences could not be loaded'), findsOneWidget);
    expect(find.text('Social activity'), findsNothing);
    expect(find.text('Save push preferences'), findsNothing);
    expect(pushWrites, 0);

    pushAvailable = true;
    
    await tester.tap(find.text('Retry push preferences'));
    await tester.pumpAndSettle();

    
    expect(find.text('Social activity'), findsOneWidget);
    expect(find.text('Orders & marketplace'), findsOneWidget);
    
    expect(find.text('Save push preferences'), findsOneWidget);
    await tester.tap(find.text('Save push preferences'));
    await tester.pumpAndSettle();
    expect(pushWrites, 1);
    expect(
      find.textContaining('Push notification preferences could not be saved'),
      findsOneWidget,
    );

    await tester.tap(find.text('Save push preferences'));
    await tester.pumpAndSettle();
    expect(pushWrites, 2);
    expect(
      find.textContaining('Push notification preferences could not be saved'),
      findsNothing,
    );
  });

}
