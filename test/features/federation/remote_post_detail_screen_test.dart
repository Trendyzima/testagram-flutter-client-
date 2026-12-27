import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/federation/remote_post_detail_screen.dart';

void main() {
  testWidgets('ActivityPub detail exposes Like, Boost, Reply and Follow actions', (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.example.test'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/federation/follow' && request.method == 'POST') {
          return http.Response(jsonEncode({'following': false, 'pending': true}), 202);
        }
        if (request.url.path == '/api/federation/replies') {
          return http.Response(jsonEncode({'published': true}), 202);
        }
        if (request.url.path == '/api/federation/interactions') {
          return http.Response(jsonEncode({'active': true, 'queued': true}), 200);
        }
        return http.Response(jsonEncode({'following': false}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: RemotePostDetailScreen(
        api: api,
        post: {
          'origin': 'activitypub',
          'object_id': 'https://remote.example/objects/post-1',
          'actor_url': 'https://remote.example/users/alex',
          'content': 'A federated post.',
          'likes': 2,
          'reposts': 1,
          'author': {'display_name': 'Alex', 'username': '@alex@remote.example'},
        },
      ),
    ));

    expect(find.text('Fediverse · ActivityPub'), findsOneWidget);
    expect(find.text('Like · 2'), findsOneWidget);
    expect(find.text('Boost · 1'), findsOneWidget);
    expect(find.text('Follow'), findsOneWidget);

    await tester.tap(find.text('Like · 2'));
    await tester.pumpAndSettle();
    expect(find.text('Liked · 3'), findsOneWidget);

    await tester.tap(find.text('Boost · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Boosted · 2'), findsOneWidget);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Pending'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'A reply from Testagram.');
    await tester.pump();
    await tester.tap(find.text('Send reply'));
    await tester.pumpAndSettle();
    expect(find.textContaining('queued for signed delivery'), findsOneWidget);

    expect(requests.map((request) => request.url.path), [
      '/api/federation/interactions',
      '/api/federation/interactions',
      '/api/federation/follow',
      '/api/federation/replies',
    ]);
    expect(requests.map((request) => request.method), ['POST', 'POST', 'POST', 'POST']);
    expect(requests.every((request) => request.headers['authorization'] == 'Bearer native-session'), isTrue);
    api.close();
  });

  testWidgets('Bluesky remote objects remain read-only in ActivityPub action surface', (tester) async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.example.test'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session',
      client: MockClient((request) async => http.Response('{}', 200)),
    );

    await tester.pumpWidget(MaterialApp(
      home: RemotePostDetailScreen(
        api: api,
        post: {
          'origin': 'atproto',
          'canonical_uri': 'at://did:plc:abc/app.bsky.feed.post/123',
          'content': 'A Bluesky post.',
          'author': {'display_name': 'Bluesky author', 'username': 'alex.bsky.social'},
        },
      ),
    ));

    expect(find.text('Bluesky · AT Protocol'), findsOneWidget);
    expect(find.textContaining('ActivityPub Like, Boost and Reply actions are not available'), findsOneWidget);
    expect(find.text('Follow'), findsNothing);
    api.close();
  });
}
