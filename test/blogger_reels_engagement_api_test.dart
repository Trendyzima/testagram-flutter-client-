import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('Blogger canonical post engagement uses the shared Testagram API', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-testagram-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {
          'reactions': {}, 'comments': {}, 'reposts': {},
          'liked': request.method == 'POST',
        }}), 200);
      }),
    );
    const postKey = 'https://creator.blogspot.com/2026/12/my-video.html';

    await api.getFeedEngagement([postKey]);
    await api.setPostLiked(postKey, liked: true);
    await api.setPostLiked(postKey, liked: false);
    await api.setPostReposted(postKey, reposted: true);
    await api.setPostReposted(postKey, reposted: false);
    await api.listPostComments(postKey);
    await api.createPostComment(postKey, 'Great video!');

    expect(requests, hasLength(7));
    expect(requests[0].method, 'GET');
    expect(requests[0].url.path, '/api/feed/engagement');
    expect(requests[0].url.queryParameters['postKeys'], postKey);
    expect(requests[1].method, 'POST');
    expect(requests[1].url.path, '/api/reactions');
    expect(jsonDecode(requests[1].body), {'postKey': postKey});
    expect(requests[2].method, 'DELETE');
    expect(jsonDecode(requests[2].body), {'postKey': postKey});
    expect(requests[3].url.path, '/api/reposts');
    expect(requests[4].method, 'DELETE');
    expect(requests[5].url.path, '/api/comments');
    expect(requests[5].url.queryParameters['postKey'], postKey);
    expect(requests[6].method, 'POST');
    expect(jsonDecode(requests[6].body), {
      'postKey': postKey,
      'body': 'Great video!',
    });
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer native-testagram-token'), isTrue);
    api.close();
  });

  test('Blogger canonical engagement rejects invalid post keys before network access', () {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    expect(() => api.setPostLiked('', liked: true), throwsArgumentError);
    expect(() => api.setPostReposted('x' * 2049, reposted: true), throwsArgumentError);
    expect(() => api.listPostComments(''), throwsArgumentError);
    expect(() => api.createPostComment('https://creator.blogspot.com/post.html', ' '),
        throwsArgumentError);
    api.close();
  });

  test('Reels engagement hydrates multiple Blogger videos in one batch request', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-testagram-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {
          'reactions': {}, 'comments': {}, 'reposts': {},
        }}), 200);
      }),
    );
    const keys = [
      'https://creator.blogspot.com/2026/12/video-one.html',
      'https://creator.blogspot.com/2026/12/video-two.html',
      'https://another.blogspot.com/2026/12/video-three.html',
    ];

    await api.getFeedEngagement(keys);

    expect(requests, hasLength(1));
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/feed/engagement');
    expect(requests.single.url.queryParameters['postKeys'], keys.join(','));
    expect(requests.single.headers['authorization'],
        'Bearer native-testagram-token');
    api.close();
  });

}
