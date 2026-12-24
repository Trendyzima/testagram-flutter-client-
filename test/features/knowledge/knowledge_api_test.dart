import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  const origin = 'https://api.blueski.top';

  test('Knowledge Q&A uses existing Main routes and enriches answers with citations', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session-token',
      client: MockClient((request) async {
        requests.add(request);
        final path = request.url.path;
        if (path == '/api/questions' && request.method == 'GET') {
          if (request.url.queryParameters.containsKey('questionId')) {
            return http.Response(jsonEncode({
              'questions': [{
                'id': 'question-1',
                'title': 'How can I improve PostgreSQL performance?',
                'body': 'Query tuning context',
                'topics': 'database,performance',
                'created_at': '2026-12-24T10:00:00Z',
                'user_id': 'member-1',
                'username': 'owner',
                'display_name': 'Owner',
                'avatar_url': null,
                'answers': 1,
                'upvotes': 2,
              }],
            }), 200);
          }
          return http.Response(jsonEncode({
            'questions': [{
              'id': 'question-1',
              'title': 'How can I improve PostgreSQL performance?',
              'body': 'Query tuning context',
              'topics': 'database,performance',
              'created_at': '2026-12-24T10:00:00Z',
              'user_id': 'member-1',
              'username': 'owner',
              'display_name': 'Owner',
              'avatar_url': null,
              'answers': 1,
              'upvotes': 2,
            }],
            'hasMore': false,
            'nextCursor': null,
          }), 200);
        }
        if (path == '/api/answers' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'answers': [{
              'id': 'answer-1',
              'body': 'Start with EXPLAIN ANALYZE and inspect the query plan.',
              'user_id': 'member-1',
              'username': 'owner',
              'display_name': 'Owner',
              'avatar_url': null,
              'accepted': 1,
              'featured': 0,
              'score': 2,
            }],
          }), 200);
        }
        if (path == '/api/me') {
          return http.Response(jsonEncode({'user': {'id': 'member-1'}}), 200);
        }
        if (path == '/api/answers/citations' && request.method == 'GET') {
          return http.Response(jsonEncode({
            'citationsByAnswer': {
              'answer-1': [{
                'id': 'citation-1',
                'answer_id': 'answer-1',
                'url': 'https://example.org/research',
                'title': 'Research',
                'source_name': 'Example Institute',
                'excerpt': '',
                'created_at': '2026-12-24T10:05:00Z',
                'submitted_by': 'member-1',
              }],
            },
          }), 200);
        }
        if (path == '/api/questions' && request.method == 'POST') {
          return http.Response(jsonEncode({
            'created': true,
            'question': {'id': 'question-2', 'title': 'New question'},
          }), 201);
        }
        if (path == '/api/answers' && request.method == 'POST') {
          return http.Response(jsonEncode({'answer': {'id': 'answer-2'}}), 201);
        }
        if (path == '/api/answers/accept') {
          return http.Response(jsonEncode({'accepted': true}), 200);
        }
        if (path == '/api/answers/citations' && request.method == 'POST') {
          return http.Response(jsonEncode({
            'citation': {'id': 'citation-2', 'url': 'https://example.org/another'},
          }), 201);
        }
        if (path == '/api/answers/citations' && request.method == 'DELETE') {
          return http.Response(jsonEncode({'deleted': true}), 200);
        }
        return http.Response(jsonEncode({'error': 'Unexpected route: $path'}), 404);
      }),
    );

    final list = await api.getKnowledgeQuestions(
      status: 'unanswered',
      mine: true,
      following: true,
      topicsFollowing: true,
      topicSlug: 'solar-energy',
      limit: 15,
    );
    final listData = list['data'] as Map;
    expect((listData['items'] as List).single['author']['username'], 'owner');
    expect(requests.first.url.path, '/api/questions');
    expect(requests.first.url.queryParameters, {
      'limit': '15',
      'sort': 'unanswered',
      'mine': 'true',
      'following': 'true',
      'topicsFollowing': 'true',
      'topic': 'solar energy',
    });

    await api.createKnowledgeQuestion(
      title: 'How can I improve PostgreSQL performance?',
      body: 'I am profiling a slow query.',
      topicSlugs: const ['database', 'performance'],
      idempotencyKey: 'question-create-123456',
    );
    expect(requests[1].url.path, '/api/questions');
    expect(requests[1].method, 'POST');
    expect(jsonDecode(requests[1].body), {
      'title': 'How can I improve PostgreSQL performance?',
      'body': 'I am profiling a slow query.',
      'topics': 'database,performance',
    });

    final detail = await api.getKnowledgeQuestion('question-1');
    final question = detail['data'] as Map;
    expect(question['author']['username'], 'owner');
    expect(question['can_accept_answer'], isTrue);
    final answer = (question['answers'] as List).single as Map;
    expect(answer['accepted'], isTrue);
    expect(answer['can_manage_citations'], isTrue);
    expect((answer['citations'] as List).single['source_name'], 'Example Institute');

    await api.createKnowledgeAnswer(
      questionId: 'question-1',
      body: 'Start with EXPLAIN ANALYZE and inspect the query plan.',
      idempotencyKey: 'answer-create-123456',
    );
    await api.acceptKnowledgeAnswer(questionId: 'question-1', answerId: 'answer-1');
    await api.createKnowledgeAnswerCitation(
      answerId: 'answer-1',
      url: 'https://example.org/another',
      title: 'Another source',
    );
    await api.deleteKnowledgeAnswerCitation(answerId: 'answer-1', citationId: 'citation-2');

    expect(requests.map((request) => request.url.path), [
      '/api/questions',
      '/api/questions',
      '/api/questions',
      '/api/answers',
      '/api/me',
      '/api/answers/citations',
      '/api/answers',
      '/api/answers/accept',
      '/api/answers/citations',
      '/api/answers/citations',
    ]);
    expect(requests[6].method, 'POST');
    expect(jsonDecode(requests[6].body), {
      'questionId': 'question-1',
      'body': 'Start with EXPLAIN ANALYZE and inspect the query plan.',
    });
    expect(jsonDecode(requests[7].body), {'answerId': 'answer-1'});
    expect(requests[8].method, 'POST');
    expect(jsonDecode(requests[8].body)['answerId'], 'answer-1');
    expect(requests[9].method, 'DELETE');
    expect(jsonDecode(requests[9].body), {
      'answerId': 'answer-1',
      'citationId': 'citation-2',
    });
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer native-session-token'), isTrue);
    api.close();
  });

  test('topics and topic follows use the existing Main discovery endpoints', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session-token',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/topics') {
          return http.Response(jsonEncode({
            'topics': [{
              'name': 'Kenya',
              'key': 'kenya',
              'count': 12,
              'following': false,
            }],
          }), 200);
        }
        if (request.url.path == '/api/topics/follow') {
          return http.Response(jsonEncode({'following': request.method == 'POST'}), 200);
        }
        if (request.url.path == '/api/questions') {
          return http.Response(jsonEncode({'questions': [], 'hasMore': false, 'nextCursor': null}), 200);
        }
        return http.Response(jsonEncode({'error': 'Unexpected route'}), 404);
      }),
    );

    final topics = await api.getKnowledgeTopics(query: 'Kenya', limit: 10);
    expect(((topics['data'] as Map)['items'] as List).single['slug'], 'kenya');
    final topic = await api.getKnowledgeTopic('kenya');
    expect((topic['data'] as Map)['name'], 'Kenya');
    await api.followKnowledgeTopic('kenya');
    await api.unfollowKnowledgeTopic('kenya');
    await api.getKnowledgeQuestions(topicSlug: 'kenya', status: 'open');
    await api.getKnowledgeQuestions(topicsFollowing: true);
    await api.getKnowledgeQuestions(before: 'opaque-cursor');

    expect(requests.map((request) => request.url.path), [
      '/api/topics',
      '/api/topics',
      '/api/topics',
      '/api/topics/follow',
      '/api/topics',
      '/api/topics/follow',
      '/api/questions',
      '/api/questions',
      '/api/questions',
    ]);
    expect(requests[0].url.queryParameters, {'q': 'Kenya'});
    expect(jsonDecode(requests[3].body), {'topic': 'Kenya'});
    expect(requests[5].method, 'DELETE');
    expect(jsonDecode(requests[5].body), {'topic': 'Kenya'});
    expect(requests[6].url.queryParameters['topic'], 'kenya');
    expect(requests[7].url.queryParameters['topicsFollowing'], 'true');
    expect(requests[8].url.queryParameters['cursor'], 'opaque-cursor');
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer native-session-token'), isTrue);
    api.close();
  });

  test('does not claim unsupported standalone followers/private question visibility', () async {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session-token',
      client: MockClient((request) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      api.createKnowledgeQuestion(
        title: 'How can I improve PostgreSQL performance?',
        visibility: 'followers',
        idempotencyKey: 'question-private-123456',
      ),
      throwsStateError,
    );
    expect(requests, 0);
    api.close();
  });
}
