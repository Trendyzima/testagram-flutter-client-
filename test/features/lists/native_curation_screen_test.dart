import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/main_blogger_api.dart';
import 'package:testagram/features/lists/native_curation_screen.dart';

void main() {
  testWidgets('Lists and Starter Packs render from the Main curation directory', (tester) async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/curation') {
          return http.Response(jsonEncode({
            'lists': [
              {
                'id': 'list-1',
                'name': 'Kenya builders',
                'description': 'People building useful things',
                'visibility': 'private',
                'is_owner': 1,
                'member_count': 1,
                'members': [
                  {'id': 'member-1', 'display_name': 'Builder One', 'username': 'builder-one'},
                ],
              },
            ],
            'packs': [
              {
                'id': 'pack-1',
                'name': 'East African creators',
                'description': 'A good starting point',
                'owner_name': 'Community curator',
                'member_count': 3,
                'feed_count': 1,
                'is_owner': 0,
                'members': [
                  {'id': 'member-2', 'display_name': 'Creator Two'},
                ],
                'feeds': [{'name': 'Kenya tech'}],
              },
              {
                'id': 'pack-owner',
                'name': 'My private pack',
                'description': 'A personal set',
                'owner_name': 'Me',
                'member_count': 2,
                'feed_count': 0,
                'is_owner': 1,
                'members': [],
                'feeds': [],
              },
            ],
          }), 200);
        }
        return http.Response(jsonEncode({
          'followed': 2,
          'skipped': 0,
          'alreadyFollowing': 0,
          'followedFeeds': 1,
          'alreadyFollowingFeeds': 0,
        }), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(home: NativeCurationScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Lists & starter packs'), findsOneWidget);
    expect(find.text('Kenya builders'), findsOneWidget);
    expect(find.text('Builder One'), findsOneWidget);
    await tester.tap(find.text('Starter packs · 2'));
    await tester.pumpAndSettle();

    expect(find.text('East African creators'), findsOneWidget);
    expect(find.text('Follow people + feeds'), findsOneWidget);
    await tester.tap(find.text('Follow people + feeds'));
    await tester.pumpAndSettle();

    expect(requests.any((request) =>
      request.url.path == '/api/starter-packs/pack-1/follow' &&
      request.method == 'POST'
    ), isTrue);
    expect(find.text('Followed 2 new people and 1 new feeds.'), findsOneWidget);

    expect(find.text('My private pack'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete starter pack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(requests.any((request) =>
      request.url.path == '/api/starter-packs/pack-owner' && request.method == 'DELETE'
    ), isTrue);
    api.close();
  });
  testWidgets('Starter pack creation includes selected public custom feeds', (tester) async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/curation') {
          return http.Response(jsonEncode({'lists': [], 'packs': []}), 200);
        }
        if (request.url.path == '/api/custom-feeds') {
          return http.Response(jsonEncode({
            'feeds': [
              {
                'id': 'feed-kenya-tech',
                'name': 'Kenya tech',
                'description': 'Local builders and product news',
                'visibility': 'public',
                'is_owner': 1,
              },
            ],
          }), 200);
        }
        if (request.url.path == '/api/members') {
          return http.Response(jsonEncode({
            'members': [
              {'id': 'member-a', 'display_name': 'Builder A', 'username': 'builder-a'},
              {'id': 'member-b', 'display_name': 'Builder B', 'username': 'builder-b'},
            ],
          }), 200);
        }
        if (request.url.path == '/api/starter-packs' && request.method == 'POST') {
          return http.Response(jsonEncode({'pack': {'id': 'pack-created'}}), 201);
        }
        return http.Response(jsonEncode({'lists': [], 'packs': [], 'feeds': []}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(home: NativeCurationScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Starter packs · 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Build pack'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byWidgetPredicate((widget) => widget is TextField && widget.decoration?.labelText == 'Pack name'), 'East African builders');
    await tester.enterText(find.byWidgetPredicate((widget) => widget is TextField && widget.decoration?.labelText == 'Find members to include'), 'Kenya');
    await tester.tap(find.byIcon(Icons.search).last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('Select member').first);
    await tester.tap(find.byTooltip('Select member').first);
    await tester.ensureVisible(find.byTooltip('Select member').last);
    await tester.tap(find.byTooltip('Select member').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Kenya tech').last);
    await tester.tap(find.text('Kenya tech').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create pack'));
    await tester.pumpAndSettle();

    final create = requests.firstWhere((request) =>
      request.url.path == '/api/starter-packs' && request.method == 'POST'
    );
    final body = jsonDecode(create.body) as Map<String, dynamic>;
    expect(body['memberIds'], ['member-a', 'member-b']);
    expect(body['feedIds'], ['feed-kenya-tech']);
    api.close();
  });

}
