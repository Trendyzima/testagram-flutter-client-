import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('Story archive API uses authenticated owner-scoped routes and stable cursor', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('{"stories":[],"has_more":false,"next_cursor":""}', 200);
      }),
    );

    await api.getSocialStoryArchive(limit: 25, cursor: '2026-12-29 10:00:00\nstory_123');
    await api.archiveSocialStory('story_123');
    await api.unarchiveSocialStory('story_123');

    expect(requests[0].method, 'GET');
    expect(requests[0].url.path, '/api/stories/archive');
    expect(requests[0].url.queryParameters['limit'], '25');
    expect(requests[0].url.queryParameters['before'], '2026-12-29 10:00:00\nstory_123');
    expect(requests[0].headers.entries.any((entry) => entry.key.toLowerCase() == 'authorization' && entry.value == 'Bearer test-token'), isTrue);

    expect(requests[1].method, 'POST');
    expect(jsonDecode(requests[1].body), {'storyId': 'story_123'});
    expect(requests[2].method, 'DELETE');
    expect(jsonDecode(requests[2].body), {'storyId': 'story_123'});
  });

  test('Story archive API rejects invalid IDs and page sizes before network access', () async {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-token',
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );

    expect(() => api.getSocialStoryArchive(limit: 51), throwsArgumentError);
    expect(() => api.archiveSocialStory('../bad'), throwsArgumentError);
    expect(() => api.unarchiveSocialStory(''), throwsArgumentError);
    expect(requests, 0);
  });
}
