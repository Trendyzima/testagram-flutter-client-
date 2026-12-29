import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  group('canonical Main Stories API', () {
    test('uses native authentication and the actual Main Story endpoints', () async {
      final requests = <http.Request>[];
      final api = BackendApi(
        baseUri: Uri.parse('https://api.blueski.top'),
        getAccessToken: ({bool forceRefresh = false}) async => 'native-social-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(jsonEncode({'ok': true, 'data': {}, 'story': {}, 'viewers': []}), 200);
        }),
      );
      const storyId = 'story_123';
      await api.getSocialStories();
      await api.createSocialStory(body: 'Story', audience: 'public', mediaAssetId: 'med_abcdefghijklm');
      await api.getSocialStory(storyId);
      await api.recordSocialStoryView(storyId);
      await api.reactToSocialStory(storyId, reaction: 'heart');
      await api.removeSocialStoryReaction(storyId);
      await api.getSocialStoryViewers(storyId: storyId, limit: 25, cursor: 'viewer-cursor');
      await api.deleteSocialStory(storyId);

      expect(requests.map((request) => '${request.method} ${request.url.path}').toList(), [
        'GET /api/stories',
        'POST /api/stories',
        'GET /api/stories/$storyId',
        'POST /api/stories/view',
        'POST /api/stories/reaction',
        'DELETE /api/stories/reaction',
        'GET /api/stories/$storyId/viewers',
        'DELETE /api/stories/$storyId',
      ]);
      expect(requests[0].url.queryParameters, {'limit': '80'});
      expect(jsonDecode(requests[1].body), {
        'body': 'Story',
        'audience': 'public',
        'mediaAssetId': 'med_abcdefghijklm',
      });
      expect(jsonDecode(requests[3].body), {'storyId': storyId});
      expect(jsonDecode(requests[4].body), {'storyId': storyId, 'reaction': 'heart'});
      expect(jsonDecode(requests[5].body), {'storyId': storyId});
      expect(requests[6].url.queryParameters, {'limit': '25', 'before': 'viewer-cursor'});
      expect(requests.every((request) =>
          request.headers['authorization'] == 'Bearer native-social-token'), isTrue);
      api.close();
    });

    test('rejects malformed Story IDs, media, audience and reaction values before network access', () {
      final api = BackendApi(
        baseUri: Uri.parse('https://api.blueski.top'),
        getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(() => api.deleteSocialStory('bad/story'), throwsArgumentError);
      expect(() => api.getSocialStoryViewers(storyId: 'bad/story'), throwsArgumentError);
      expect(() => api.createSocialStory(body: ''), throwsArgumentError);
      expect(() => api.createSocialStory(body: 'Story', audience: 'close_friends'), throwsArgumentError);
      expect(() => api.createSocialStory(body: 'Story', mediaAssetId: 'users/owner/not-a-media-id'), throwsArgumentError);
      expect(() => api.createSocialStory(body: 'Story', audience: 'followers', mediaAssetId: 'med_abcdefghijklm'), throwsArgumentError);
      expect(() => api.createSocialStory(body: List.filled(2001, 'x').join()), throwsArgumentError);
      expect(() => api.reactToSocialStory('story_123', reaction: '🔥'), throwsArgumentError);
      api.close();
    });
  });

}
