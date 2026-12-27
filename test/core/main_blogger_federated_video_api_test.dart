import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/main_blogger_api.dart';

void main() {
  test('Main Reels API discovers federated posts and uses signed ActivityPub actions', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/federation/discovery') {
          return http.Response(jsonEncode({
            'posts': [
              {
                'objectId': 'https://remote.example/objects/video-1',
                'actorUrl': 'https://remote.example/users/alex',
                'attachments': [
                  {'type': 'Video', 'url': 'https://media.remote.example/video.mp4', 'mediaType': 'video/mp4'}
                ],
              }
            ],
            'hasMore': true,
            'nextOffset': 60,
          }), 200);
        }
        if (request.url.path == '/api/federation/interactions') {
          return http.Response(jsonEncode({'active': request.method == 'POST', 'queued': true}), 200);
        }
        if (request.url.path == '/api/federation/follow') {
          return http.Response(jsonEncode({'following': false, 'pending': request.method == 'POST'}), 202);
        }
        if (request.url.path == '/api/federation/replies') {
          return http.Response(jsonEncode({'published': true}), 202);
        }
        return http.Response('{}', 404);
      }),
    );

    final discovery = await api.getFederatedDiscovery(limit: 60, offset: 60);
    final like = await api.setFederatedInteraction(
      objectId: 'https://remote.example/objects/video-1',
      type: 'Like',
      active: true,
    );
    final boost = await api.setFederatedInteraction(
      objectId: 'https://remote.example/objects/video-1',
      type: 'Announce',
      active: false,
    );
    final follow = await api.setFederatedFollow(
      actorUrl: 'https://remote.example/users/alex',
      following: true,
    );
    final reply = await api.replyToFederatedPost(
      objectId: 'https://remote.example/objects/video-1',
      content: 'A reply from the unified Reels player.',
    );

    expect(discovery['posts'], hasLength(1));
    expect(discovery['nextOffset'], 60);
    expect(like['active'], isTrue);
    expect(boost['active'], isFalse);
    expect(follow['pending'], isTrue);
    expect(reply['published'], isTrue);
    expect(requests.map((request) => request.url.path), [
      '/api/federation/discovery',
      '/api/federation/interactions',
      '/api/federation/interactions',
      '/api/federation/follow',
      '/api/federation/replies',
    ]);
    expect(requests.first.url.queryParameters, {'limit': '60', 'offset': '60'});
    expect(requests.map((request) => request.method), ['GET', 'POST', 'DELETE', 'POST', 'POST']);
    expect(requests.skip(1).every((request) => request.headers.entries.any((entry) =>
      entry.key.toLowerCase() == 'authorization' && entry.value.startsWith('Bearer '))), isTrue);
    expect(jsonDecode(requests[2].body), {
      'objectId': 'https://remote.example/objects/video-1',
      'type': 'Announce',
    });
    expect(jsonDecode(requests[4].body), {
      'objectId': 'https://remote.example/objects/video-1',
      'content': 'A reply from the unified Reels player.',
    });
    api.close();
  });
}
