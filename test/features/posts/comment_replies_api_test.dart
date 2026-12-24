import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  BackendApi apiWith(http.Client client) => BackendApi(
        baseUri: Uri.parse('https://api.blueski.top'),
        getAccessToken: ({bool forceRefresh = false}) async => 'nested-replies-token',
        client: client,
      );

  test('reads top-level recursive replies with a forward keyset cursor', () async {
    late http.Request captured;
    final api = apiWith(MockClient((request) async {
      captured = request;
      return http.Response(jsonEncode({
        'ok': true,
        'data': {
          'replies': [],
          'hasMore': false,
          'nextCursor': null,
        },
      }), 200);
    }));

    final response = await api.listCommentReplies(
      parentCommentId: 'root-comment-123',
      limit: 30,
      afterCreatedAt: '2026-12-24T10:00:00.000Z',
      afterId: 'reply-cursor-123',
    );

    expect(captured.method, 'GET');
    expect(captured.url.path, '/api/comment-replies');
    expect(captured.url.queryParameters, {
      'parentCommentId': 'root-comment-123',
      'limit': '30',
      'afterCreatedAt': '2026-12-24T10:00:00.000Z',
      'afterId': 'reply-cursor-123',
    });
    expect(captured.headers['authorization'], 'Bearer nested-replies-token');
    expect((response['data'] as Map)['replies'], isEmpty);
    api.close();
  });

  test('reads a nested branch using only its immediate parent reply ID', () async {
    late http.Request captured;
    final api = apiWith(MockClient((request) async {
      captured = request;
      return http.Response(jsonEncode({
        'ok': true,
        'data': {'replies': [], 'hasMore': false, 'nextCursor': null},
      }), 200);
    }));

    await api.listCommentReplies(
      parentReplyId: 'parent-reply-456',
      limit: 50,
    );

    expect(captured.url.queryParameters, {
      'parentReplyId': 'parent-reply-456',
      'limit': '50',
    });
    api.close();
  });

  test('creates a nested reply under the requested immediate parent', () async {
    late http.Request captured;
    final api = apiWith(MockClient((request) async {
      captured = request;
      return http.Response(jsonEncode({
        'ok': true,
        'data': {'created': true, 'reply': {'id': 'reply-created-789'}},
      }), 201);
    }));

    await api.createCommentReply(
      parentReplyId: 'parent-reply-456',
      content: '  A thoughtful follow-up  ',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/comment-replies');
    expect(jsonDecode(captured.body), {
      'parentReplyId': 'parent-reply-456',
      'body': 'A thoughtful follow-up',
    });
    api.close();
  });

  test('rejects ambiguous parents, malformed cursor pairs and invalid limits', () async {
    final api = apiWith(MockClient((_) async => http.Response('{}', 200)));

    await expectLater(
      api.listCommentReplies(),
      throwsArgumentError,
    );
    await expectLater(
      api.listCommentReplies(parentCommentId: 'root', parentReplyId: 'reply'),
      throwsArgumentError,
    );
    await expectLater(
      api.listCommentReplies(parentCommentId: 'root', afterCreatedAt: 'timestamp'),
      throwsArgumentError,
    );
    await expectLater(
      api.listCommentReplies(parentCommentId: 'root', limit: 51),
      throwsArgumentError,
    );
    expect(
      () => api.createCommentReply(
        parentCommentId: 'root',
        parentReplyId: 'reply',
        content: 'invalid',
      ),
      throwsArgumentError,
    );
    expect(
      () => api.createCommentReply(parentCommentId: 'root', content: '   '),
      throwsArgumentError,
    );
    api.close();
  });
}
