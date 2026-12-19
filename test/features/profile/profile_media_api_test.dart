import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('adapts Main member timeline pages into profile media pagination', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({
          'posts': [
            {
              'id': 'image-1',
              'html': 'Photo post',
              'image': 'https://cdn.testagram.site/photo.jpg',
              'video': '',
            },
            {
              'id': 'article-1',
              'html': 'Text only',
              'image': '',
              'video': '',
            },
          ],
          'hasMore': true,
        }), 200);
      }),
    );

    final response = await api.getProfilePosts(
      '123e4567-e89b-42d3-a456-426614174000',
      mediaOnly: true,
    );

    expect(requests.single.url.path, '/api/members/posts');
    expect(requests.single.url.queryParameters, {
      'userId': '123e4567-e89b-42d3-a456-426614174000',
      'limit': '20',
      'offset': '0',
    });
    final data = response['data'] as Map;
    expect(data['posts'], hasLength(1));
    expect(data['next_cursor'], '2');
    expect(data['has_more'], isTrue);
    api.close();
  });
}
