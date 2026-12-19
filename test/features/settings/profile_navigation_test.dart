import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/settings/settings_screen.dart';

void main() {
  testWidgets('My profile resolves the native session through Main APIs',
      (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/api/me') {
        return http.Response(jsonEncode({
          'user': {
            'id': '123e4567-e89b-42d3-a456-426614174000',
            'displayName': 'Test User',
            'avatarUrl': '',
          },
        }), 200);
      }
      if (request.url.path == '/api/members') {
        return http.Response(jsonEncode({
          'member': {
            'id': '123e4567-e89b-42d3-a456-426614174000',
            'username': 'test_user',
            'display_name': 'Test User',
            'is_private': 1,
            'is_following': 0,
            'followers': 3,
            'following': 5,
          },
        }), 200);
      }
      if (request.url.path == '/api/profile/links') {
        return http.Response(jsonEncode({'links': []}), 200);
      }
      return http.Response('{}', 404);
    });
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.example'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: client,
    );

    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        api: api,
        themeMode: ThemeMode.system,
        onThemeModeChanged: (_) {},
        onSignOut: () async {},
      ),
    ));

    expect(find.text('My profile'), findsOneWidget);
    await tester.tap(find.text('My profile'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Test User'), findsOneWidget);
    expect(find.text('@test_user'), findsOneWidget);
    expect(requests.any((request) => request.url.path == '/api/me'), isTrue);
    expect(requests.any((request) =>
        request.url.path == '/api/members' &&
        request.url.queryParameters['userId'] ==
            '123e4567-e89b-42d3-a456-426614174000'), isTrue);
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer test-jwt'), isTrue);

    api.close();
  });
}
