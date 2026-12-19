import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:testagram/core/main_blogger_api.dart';

void main() {
  test('Main-backed Reels discovery and playback resolution use typed SDK routes', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/public/videos') {
          return http.Response(jsonEncode({'feed': {'entry': []}}), 200);
        }
        return http.Response(jsonEncode({
          'provider': 'blogger',
          'resolved': true,
          'playerMode': 'blogger_native',
          'videoUrl': 'https://www.blogger.com/video.g?token=opaque',
        }), 200);
      }),
    );

    final feed = await api.getPublicVideos(startIndex: 31);
    final player = await api.resolvePublicBloggerVideo(
      'https://creator.blogspot.com/2026/12/reel.html',
    );

    expect(feed['feed'], isA<Map>());
    expect(player['provider'], 'blogger');
    expect(requests, hasLength(2));
    expect(requests[0].url.path, '/api/public/videos');
    expect(requests[0].url.queryParameters, {'maxResults': '30', 'startIndex': '31'});
    expect(requests[1].url.path, '/api/public/blogger-video');
    expect(requests[1].url.queryParameters, {
      'postKey': 'https://creator.blogspot.com/2026/12/reel.html',
    });
    expect(requests.every((request) => !request.headers.containsKey('authorization')), isTrue);
    api.close();
  });

  test('Main-backed Reels social actions use the central typed API SDK', () async {
    final requests = <http.Request>[];
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'native-main-access-token-12345678901234567890',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {
          'reactions': {}, 'comments': {}, 'reposts': {},
        }}), 200);
      }),
    );
    const postKey = 'https://creator.blogspot.com/2026/12/reel.html';

    await api.getFeedEngagement([postKey, postKey]);
    await api.setPostLiked(postKey, liked: true);
    await api.setPostLiked(postKey, liked: false);
    await api.setPostReposted(postKey, reposted: true);
    await api.setPostReposted(postKey, reposted: false);
    await api.listPostComments(postKey);
    await api.createPostComment(postKey, 'Excellent video');

    expect(requests, hasLength(7));
    expect(requests[0].method, 'GET');
    expect(requests[0].url.origin, 'https://api.blueski.top');
    expect(requests[0].url.path, '/api/feed/engagement');
    expect(requests[0].url.queryParameters['postKeys'], postKey);
    expect(requests[1].method, 'POST');
    expect(requests[1].url.path, '/api/reactions');
    expect(jsonDecode(requests[1].body), {'postKey': postKey});
    expect(requests[2].method, 'DELETE');
    expect(requests[2].url.path, '/api/reactions');
    expect(requests[3].method, 'POST');
    expect(requests[3].url.path, '/api/reposts');
    expect(requests[4].method, 'DELETE');
    expect(requests[4].url.path, '/api/reposts');
    expect(requests[5].method, 'GET');
    expect(requests[5].url.path, '/api/comments');
    expect(requests[5].url.queryParameters['postKey'], postKey);
    expect(requests[6].method, 'POST');
    expect(requests[6].url.path, '/api/comments');
    expect(jsonDecode(requests[6].body), {
      'postKey': postKey,
      'body': 'Excellent video',
    });
    expect(requests.every((request) =>
        request.headers['authorization'] ==
        'Bearer native-main-access-token-12345678901234567890'), isTrue);
    api.close();
  });

  test('Main-backed Reels social actions reject invalid keys before network access', () async {
    var requestCount = 0;
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'token',
      client: MockClient((_) async {
        requestCount += 1;
        return http.Response('{}', 200);
      }),
    );

    await expectLater(api.setPostLiked('', liked: true), throwsArgumentError);
    await expectLater(
      api.setPostReposted('x' * 2049, reposted: true),
      throwsArgumentError,
    );
    await expectLater(api.listPostComments(''), throwsArgumentError);
    await expectLater(api.createPostComment('', 'reply'), throwsArgumentError);
    expect(requestCount, 0);
    api.close();
  });
}
