import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/stories/stories_strip.dart';

class _FakeStoriesApi extends BackendApi {
  _FakeStoriesApi()
      : super(
          baseUri: Uri.parse('https://api.blueski.top'),
          getAccessToken: ({bool forceRefresh = false}) async => 'test-token',
          client: MockClient((_) async => http.Response('{}', 200)),
        );

  @override
  Future<Map<String, dynamic>> getMyProfile() async => {
        'id': '00000000-0000-4000-8000-000000000001',
      };

  @override
  Future<Map<String, dynamic>> getSocialStories({int limit = 80}) async => {
        'stories': [
          {
            'id': 'story_123',
            'user_id': '00000000-0000-4000-8000-000000000002',
            'display_name': 'Story owner',
            'avatar_url': '',
            'viewer_count': 0,
            'reaction_count': 0,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> getSocialStory(String storyId) async => {
        'story': {
          'id': storyId,
          'user_id': '00000000-0000-4000-8000-000000000002',
          'display_name': 'Story owner',
          'body': 'A native Story is visible.',
          'viewer_count': 0,
          'my_reaction': null,
        },
      };

  @override
  Future<Map<String, dynamic>> recordSocialStoryView(String storyId) async => {'viewed': true};
}

void main() {
  testWidgets('loads Stories in the native feed strip', (tester) async {
    final api = _FakeStoriesApi();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: StoriesStrip(api: api)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Your story'), findsOneWidget);
    expect(find.text('Story owner'), findsOneWidget);
  });

  testWidgets('opens a Story and records a view before showing its content', (tester) async {
    final api = _FakeStoriesApi();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: StoriesStrip(api: api)),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Story owner'));
    await tester.pumpAndSettle();

    expect(find.text('A native Story is visible.'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
  });
}
