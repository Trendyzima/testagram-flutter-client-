import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/communities/community_events_screen.dart';

void main() {
  testWidgets('community events screen hides private communities from non-members', (tester) async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        if (request.url.path == '/api/communities') {
          return http.Response(jsonEncode({
            'communities': [
              {'id': 'public-1', 'name': 'Public Builders', 'topic': 'Technology', 'privacy': 'public', 'is_member': 0},
              {'id': 'private-1', 'name': 'Private Admin Circle', 'topic': 'Private', 'privacy': 'private', 'is_member': 0},
              {'id': 'private-2', 'name': 'Members Workshop', 'topic': 'Education', 'privacy': 'private', 'is_member': 1},
            ],
          }), 200);
        }
        if (request.url.path == '/api/communities/events') {
          final id = request.url.queryParameters['communityId'];
          return http.Response(jsonEncode({
            'events': [
              {
                'id': 'event-$id',
                'title': id == 'private-2' ? 'Members-only workshop' : 'Open community meetup',
                'starts_at': DateTime.now().add(const Duration(days: 2)).toIso8601String(),
                'creator_name': 'Community host',
                'going_count': 2,
                'interested_count': 1,
                'my_rsvp': '',
                'is_creator': 0,
              },
            ],
          }), 200);
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(api.close);

    await tester.pumpWidget(MaterialApp(home: CommunityEventsScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Public Builders'), findsOneWidget);
    expect(find.text('Private Admin Circle'), findsNothing);
    expect(find.text('Open community meetup'), findsOneWidget);

    await tester.tap(find.text('Members Workshop'));
    await tester.pumpAndSettle();
    expect(find.text('Members-only workshop'), findsOneWidget);
  });
}
