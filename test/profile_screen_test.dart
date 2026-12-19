import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/profile/profile_screen.dart';

void main() {
  const userId = '123e4567-e89b-42d3-a456-426614174000';

  testWidgets('loads Main member posts and exposes Posts, Media, Replies and Reposts',
      (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.example'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/members' &&
            request.url.queryParameters['userId'] == userId) {
          return http.Response(jsonEncode({
            'member': {
              'id': userId,
              'username': 'public_member',
              'display_name': 'Public Member',
              'is_private': 0,
              'is_following': 0,
              'followers': 4,
              'following': 2,
            },
          }), 200);
        }
        if (request.url.path == '/api/profile/links') {
          return http.Response(jsonEncode({'links': []}), 200);
        }
        if (request.url.path == '/api/members/posts') {
          return http.Response(jsonEncode({
            'posts': [
              {
                'id': 'post-1',
                'title': 'Public image',
                'html': 'A public image post',
                'image': 'https://cdn.testagram.site/member-image.jpg',
                'video': '',
                'published': '2026-12-19T10:00:00Z',
              },
            ],
            'hasMore': false,
          }), 200);
        }
        if (request.url.path == '/api/members/activity') {
          return http.Response(jsonEncode({
            'activity': [],
            'hasMore': false,
          }), 200);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: ProfileScreen(api: api, userId: userId),
    ));
    await tester.pumpAndSettle();

    expect(requests.any((request) =>
        request.url.path == '/api/members/posts' &&
        request.url.queryParameters['userId'] == userId), isTrue);
    await tester.scrollUntilVisible(
      find.text('A public image post'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('A public image post'), findsOneWidget);

    for (final tab in ['Media', 'Replies', 'Reposts']) {
      await tester.scrollUntilVisible(
        find.text(tab),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(find.text(tab), findsWidgets);
    }
    expect(requests.any((request) =>
        request.url.path == '/api/members/activity' &&
        request.url.queryParameters['kind'] == 'replies'), isTrue);
    expect(requests.any((request) =>
        request.url.path == '/api/members/activity' &&
        request.url.queryParameters['kind'] == 'reposts'), isTrue);
    api.close();
  });

  testWidgets('does not request posts for a private profile without accepted follow',
      (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.example'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/members') {
          return http.Response(jsonEncode({
            'member': {
              'id': userId,
              'username': 'private_member',
              'display_name': 'Private Member',
              'is_private': 1,
              'is_following': 0,
              'followers': 1,
              'following': 1,
            },
          }), 200);
        }
        if (request.url.path == '/api/profile/links') {
          return http.Response(jsonEncode({'error': 'This profile is private'}), 403);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: ProfileScreen(api: api, userId: userId),
    ));
    await tester.pumpAndSettle();

    expect(find.text('This account is private. Follow to see their posts.'),
        findsOneWidget);
    expect(requests.any((request) =>
        request.url.path == '/api/members/posts'), isFalse);
    api.close();
  });
}
