import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/main_blogger_api.dart';
import 'package:testagram/features/stories/stories_strip.dart';

void main() {
  const origin = 'https://api.blueski.top';
  const token = 'mobile-access-token-123456789012345678901234567890123456';

  testWidgets('shows Stories in the feed and opens a native composer', (tester) async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => token,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/stories' && request.method == 'GET') {
          return http.Response(jsonEncode({'stories': [], 'expiresInHours': 24}), 200);
        }
        if (request.url.path == '/api/stories' && request.method == 'POST') {
          return http.Response(jsonEncode({'created': true, 'story': {'id': 'story_123'}}), 201);
        }
        if (request.url.path == '/api/media') {
          return http.Response(jsonEncode({'media': []}), 200);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StoriesStrip(api: api, accountUserId: 'user-1'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Stories'), findsOneWidget);
    expect(find.text('Your Story'), findsOneWidget);

    await tester.tap(find.text('Your Story'));
    await tester.pumpAndSettle();
    expect(find.text('Create a Story'), findsOneWidget);
    expect(find.text('Share for 24 hours'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'A moment from today');
    await tester.tap(find.text('Share for 24 hours'));
    await tester.pumpAndSettle();

    final create = requests.where((request) =>
        request.method == 'POST' && request.url.path == '/api/stories').single;
    expect(jsonDecode(create.body), {
      'body': 'A moment from today',
      'audience': 'public',
    });
    api.close();
  });

  testWidgets('private-profile Stories default to followers-only and explain public media restrictions', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => token,
      client: MockClient((request) async {
        if (request.url.path == '/api/stories') {
          return http.Response(jsonEncode({'stories': [], 'expiresInHours': 24}), 200);
        }
        if (request.url.path == '/api/media') {
          return http.Response(jsonEncode({'media': []}), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StoriesStrip(api: api, accountUserId: 'user-1', privateProfile: true),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your Story'));
    await tester.pumpAndSettle();
    expect(find.text('Followers only'), findsOneWidget);
    expect(find.text('Followers-only and private-profile Stories are text-only.'), findsOneWidget);
    api.close();
  });
}
