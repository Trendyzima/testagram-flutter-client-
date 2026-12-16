import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('Flutter reads the shared Main Blogger video feed and rejects third-party embeds', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        requests.add(request);
        expect(request.url.path, '/api/public/videos');
        return http.Response(jsonEncode({
          'feed': {
            'entry': [
              {
                'id': {'\$t': 'https://creator.blogspot.com/2026/12/native-mp4.html'},
                'title': {'\$t': 'Creator MP4'},
                'content': {'\$t': '<video><source src="https://blogger.googleusercontent.com/video/upload/clip.mp4"></video>'},
                'author': [{'name': {'\$t': 'Creator'}}],
                'media\$thumbnail': {'url': 'https://blogger.googleusercontent.com/img/poster.jpg'},
              },
              {
                'id': {'\$t': 'https://creator.blogspot.com/2026/12/native-player.html'},
                'title': {'\$t': 'Blogger native player'},
                'content': {'\$t': '<iframe src="https://www.blogger.com/video.g?token=SignedBloggerToken123456"></iframe>'},
                'author': [{'name': {'\$t': 'Creator'}}],
              },
              {
                'id': {'\$t': 'https://creator.blogspot.com/2026/12/youtube.html'},
                'title': {'\$t': 'External embed is not a native Testagram video'},
                'content': {'\$t': '<iframe src="https://www.youtube.com/embed/AbCdEfGh_12"></iframe>'},
              },
            ],
          },
        }), 200);
      }),
    );

    final items = await api.getVideoFeed();

    expect(requests, hasLength(1));
    expect(requests.single.url.queryParameters, {
      'maxResults': '50',
      'startIndex': '1',
    });
    expect(items, hasLength(2));
    expect(items[0]['provider'], 'blogger');
    expect(items[0]['video_url'], 'https://blogger.googleusercontent.com/video/upload/clip.mp4');
    expect(items[0]['native_player_url'], isNull);
    expect(items[1]['video_url'], isNull);
    expect(items[1]['native_player_url'],
        'https://www.blogger.com/video.g?token=SignedBloggerToken123456');
    api.close();
  });

  test('Flutter refuses a public video feed response that is not the Main Blogger envelope', () async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((_) async => http.Response(jsonEncode([
        {'id': 'youtube-video-1', 'manifest': '/api/video/uploads/youtube-video-1/manifest'}
      ]), 200)),
    );
    await expectLater(api.getVideoFeed(), throwsA(isA<FormatException>()));
    api.close();
  });
}
