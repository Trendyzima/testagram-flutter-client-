import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/main_blogger_api.dart';
import 'package:testagram/features/settings/mute_preferences_card.dart';

void main() {
  const origin = 'https://api.blueski.top';
  const token = 'mobile-access-token-123456789012345678901234567890123456';

  testWidgets('loads private mutes, adds a keyword and mutes a searched member', (tester) async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => token,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/mutes' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'users': [{
              'id': 'member-muted',
              'display_name': 'Muted Member',
              'username': 'muted',
              'avatar_url': null,
              'profile_url': null,
            }],
            'keywords': [{'keyword': 'spoilers'}],
          }), 200);
        }
        if (request.url.path == '/api/members') {
          return http.Response(jsonEncode({
            'members': [{
              'id': 'member-alice',
              'display_name': 'Alice',
              'username': 'alice',
              'avatar_url': null,
              'profile_url': null,
            }],
          }), 200);
        }
        return http.Response(jsonEncode({'muted': true}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          MutePreferencesCard(api: api, currentUserId: 'user-1'),
        ]),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Muted accounts & keywords'), findsOneWidget);
    expect(find.text('spoilers'), findsOneWidget);
    expect(find.text('Muted members (1)'), findsOneWidget);

    final keywordField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Add a word or phrase',
    );
    await tester.enterText(keywordField, 'breaking news');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(requests.any((request) =>
        request.method == 'POST' &&
        request.url.path == '/api/mutes/keywords' &&
        jsonDecode(request.body)['keyword'] == 'breaking news'), isTrue);

    final memberField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Find a member to mute',
    );
    await tester.enterText(memberField, 'alice');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);
    await tester.tap(find.text('Mute').last);
    await tester.pumpAndSettle();
    expect(requests.any((request) =>
        request.method == 'POST' &&
        request.url.path == '/api/mutes' &&
        jsonDecode(request.body)['userId'] == 'member-alice'), isTrue);

    api.close();
  });
}
