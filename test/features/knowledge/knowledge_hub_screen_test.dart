import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/main_blogger_api.dart';
import 'package:testagram/features/knowledge/knowledge_hub_screen.dart';

void main() {
  testWidgets('knowledge hub loads authenticated question lanes and exposes composer', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async => http.Response(
        jsonEncode({'ok': true, 'data': {'items': [], 'has_more': false}}),
        200,
      )),
    );

    await tester.pumpWidget(MaterialApp(home: KnowledgeHubScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Knowledge'), findsOneWidget);
    expect(find.text('Topics'), findsOneWidget);
    expect(find.text('For you'), findsOneWidget);
    expect(find.text('Following'), findsOneWidget);
    expect(find.text('Topic feed'), findsOneWidget);
    expect(find.text('Unanswered'), findsOneWidget);
    expect(find.text('Your questions'), findsOneWidget);
    expect(find.text('Ask a question'), findsOneWidget);
    expect(find.text('No questions here yet.'), findsOneWidget);
    api.close();
  });

  testWidgets('question composer validates title and offers visibility controls', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async => http.Response(
        jsonEncode({'ok': true, 'data': {'items': []}}),
        200,
      )),
    );

    await tester.pumpWidget(MaterialApp(home: KnowledgeHubScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask a question'));
    await tester.pumpAndSettle();

    expect(find.text('Ask the community'), findsOneWidget);
    expect(find.textContaining('Questions are public.'), findsOneWidget);
    expect(find.text('Publish question'), findsOneWidget);
    api.close();
  });

  testWidgets('Unanswered tab requests unanswered questions rather than the popular feed', (tester) async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/topics') {
          return http.Response(jsonEncode({'topics': []}), 200);
        }
        return http.Response(jsonEncode({'questions': [], 'hasMore': false, 'nextCursor': null}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(home: KnowledgeHubScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unanswered'));
    await tester.pumpAndSettle();

    expect(requests.any((request) =>
      request.url.path == '/api/questions' &&
      request.url.queryParameters['sort'] == 'unanswered'
    ), isTrue);
    api.close();
  });

  testWidgets('Knowledge topics can be discovered, followed and opened', (tester) async {
    var following = false;
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        if (request.url.path == '/api/topics') {
          return http.Response(jsonEncode({
            'topics': [{
              'key': 'kenya',
              'name': 'Kenya',
              'count': 12,
              'following': following,
            }],
          }), 200);
        }
        if (request.url.path == '/api/topics/follow' && request.method == 'POST') {
          following = true;
          return http.Response(jsonEncode({'following': true}), 200);
        }
        if (request.url.path == '/api/topics/follow' && request.method == 'DELETE') {
          following = false;
          return http.Response(jsonEncode({'following': false}), 200);
        }
        if (request.url.path == '/api/questions') {
          return http.Response(jsonEncode({'questions': [], 'hasMore': false, 'nextCursor': null}), 200);
        }
        return http.Response(jsonEncode({'topics': []}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(home: KnowledgeHubScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Topics'));
    await tester.pumpAndSettle();

    expect(find.text('Kenya'), findsOneWidget);
    expect(find.text('12 mentions'), findsOneWidget);
    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Following'), findsNWidgets(2));

    await tester.tap(find.text('Kenya'));
    await tester.pumpAndSettle();
    expect(find.text('Kenya'), findsWidgets);
    expect(find.text('12 mentions'), findsOneWidget);
    api.close();
  });

  testWidgets('Knowledge question feeds load the next cursor page', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        if (request.url.path == '/api/questions' &&
            request.url.queryParameters['cursor'] == 'opaque-page-two') {
          return http.Response(jsonEncode({
            'questions': [{
              'id': 'question-2',
              'title': 'Second page question title',
              'body': '',
              'topics': '',
              'created_at': '2026-12-24T10:00:00Z',
              'user_id': 'member-two',
              'username': 'member-two',
              'display_name': 'Member Two',
              'avatar_url': null,
              'answers': 0,
              'upvotes': 0,
            }],
            'hasMore': false,
            'nextCursor': null,
          }), 200);
        }
        if (request.url.path == '/api/questions') {
          return http.Response(jsonEncode({
            'questions': [{
              'id': 'question-1',
              'title': 'First page question title',
              'body': '',
              'topics': '',
              'created_at': '2026-12-24T09:00:00Z',
              'user_id': 'member-one',
              'username': 'member-one',
              'display_name': 'Member One',
              'avatar_url': null,
              'answers': 0,
              'upvotes': 0,
            }],
            'hasMore': true,
            'nextCursor': 'opaque-page-two',
          }), 200);
        }
        return http.Response(jsonEncode({'ok': true, 'data': {'items': []}}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(home: KnowledgeHubScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('First page question title'), findsOneWidget);
    expect(find.text('Load more questions'), findsOneWidget);
    await tester.tap(find.text('Load more questions'));
    await tester.pumpAndSettle();

    expect(find.text('First page question title'), findsOneWidget);
    expect(find.text('Second page question title'), findsOneWidget);
    expect(find.text('Load more questions'), findsNothing);
    api.close();
  });

  testWidgets('answer sources are visible and citation controls are author-only', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        if (request.url.path == '/api/questions' && request.method == 'GET') {
          final question = {
            'id': 'question-sources',
            'title': 'How do I cite reliable research?',
            'body': 'A question with a source-backed answer.',
            'topics': 'research',
            'created_at': '2026-12-24T10:00:00Z',
            'user_id': 'member-one',
            'username': 'member-one',
            'display_name': 'Member One',
            'avatar_url': null,
            'answers': 1,
            'upvotes': 0,
          };
          return http.Response(jsonEncode({
            'questions': [question],
            'hasMore': false,
            'nextCursor': null,
          }), 200);
        }
        if (request.url.path == '/api/answers' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'answers': [{
              'id': 'answer-source',
              'body': 'Use primary research and explain its limits.',
              'user_id': 'member-one',
              'username': 'member-one',
              'display_name': 'Member One',
              'avatar_url': null,
              'accepted': 1,
              'featured': 0,
              'score': 0,
            }],
          }), 200);
        }
        if (request.url.path == '/api/me') {
          return http.Response(jsonEncode({'user': {'id': 'member-one'}}), 200);
        }
        if (request.url.path == '/api/answers/citations' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'citationsByAnswer': {
              'answer-source': [{
                'id': 'citation-source',
                'answer_id': 'answer-source',
                'url': 'https://example.org/research',
                'title': 'Primary research',
                'source_name': 'Example Institute',
                'excerpt': '',
                'created_at': '2026-12-24T10:05:00Z',
                'submitted_by': 'member-one',
              }],
            },
          }), 200);
        }
        return http.Response(jsonEncode({'error': 'Unexpected route'}), 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(home: KnowledgeHubScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('How do I cite reliable research?'));
    await tester.pumpAndSettle();

    expect(find.text('Sources and references'), findsOneWidget);
    expect(find.text('Primary research'), findsOneWidget);
    expect(find.text('Add a source'), findsOneWidget);
    expect(find.text('Attach source'), findsOneWidget);
    api.close();
  });

  testWidgets('sidebar topic destination opens the canonical topic page', (tester) async {
    final requested = <String>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requested.add(request.url.path);
        if (request.url.path == '/api/topics') {
          return http.Response(jsonEncode({
            'topics': [{
              'key': 'kenya',
              'name': 'Kenya',
              'count': 3,
              'following': false,
            }],
          }), 200);
        }
        if (request.url.path == '/api/questions') {
          return http.Response(jsonEncode({'questions': [], 'hasMore': false, 'nextCursor': null}), 200);
        }
        return http.Response(jsonEncode({'topics': []}), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: KnowledgeTopicScreen(api: api, slug: 'kenya'),
    ));
    await tester.pumpAndSettle();

    expect(requested, contains('/api/topics'));
    expect(requested, isNot(contains('/api/knowledge/topics/kenya')));
    expect(find.text('Kenya'), findsOneWidget);
    expect(find.text('3 mentions'), findsOneWidget);
    
    api.close();
  });

}
