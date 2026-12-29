import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/posts/saved_posts_screen.dart';

void main() {
  testWidgets('opens and creates owner-only bookmark collections from Bookmarks', (tester) async {
    final requests = <http.Request>[];
    var collections = <Map<String, dynamic>>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-access-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/bookmarks' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'data': {'posts': [], 'has_more': false, 'next_cursor': ''},
            'bookmarks': [],
          }), 200);
        }
        if (request.url.path == '/api/bookmark-collections' && request.method == 'GET') {
          return http.Response(jsonEncode({'collections': collections}), 200);
        }
        if (request.url.path == '/api/bookmark-collections' && request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          collections = [{
            'id': 'bkc_test123',
            'name': body['name'],
            'description': body['description'],
            'visibility': 'private',
            'item_count': 0,
          }];
          return http.Response(jsonEncode({
            'created': true,
            'collection': collections.first,
          }), 201);
        }
        return http.Response(jsonEncode({'error': 'unexpected route'}), 404);
      }),
    );
    addTearDown(api.close);

    await tester.pumpWidget(MaterialApp(home: SavedPostsScreen(api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Private collections'));
    await tester.pumpAndSettle();

    expect(find.text('Private collections'), findsOneWidget);
    expect(find.text('Create a private collection to organize your bookmarks.'), findsOneWidget);

    await tester.tap(find.text('New collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Collection name'), 'Research');
    await tester.enterText(find.widgetWithText(TextField, 'Description (optional)'), 'Saved sources');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(find.text('Research'), findsOneWidget);
    expect(find.textContaining('Saved sources'), findsOneWidget);
    expect(find.textContaining('0 saved posts · Private'), findsOneWidget);
    expect(requests.any((request) =>
      request.method == 'POST' &&
      request.url.path == '/api/bookmark-collections'), isTrue);
  });
}
