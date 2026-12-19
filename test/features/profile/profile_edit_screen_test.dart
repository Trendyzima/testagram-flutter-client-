import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/profile/profile_edit_screen.dart';

void main() {
  testWidgets('profile editor saves through Main and selects only owned Blogger images',
      (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path == '/api/media') {
          return http.Response(jsonEncode({
            'media': [
              {
                'id': 'med_profile_image_123',
                'blog_id': 'owned-blog-1',
                'filename': 'member-photo.jpg',
                'mime_type': 'image/jpeg',
                'media_url': 'https://blogger.googleusercontent.com/member-photo.jpg',
              },
            ],
          }), 200);
        }
        if (request.method == 'POST' && request.url.path == '/api/profiles/link') {
          return http.Response(jsonEncode({
            'linked': true,
            'username': 'testmember',
            'handle': 'testmember',
            'displayName': 'Test Member',
            'bio': 'Building with Testagram',
            'website': 'https://testagram.site',
            'location': 'Nairobi, Kenya',
            'headline': 'Builder',
            'pronouns': '',
            'profileCategory': 'Creator',
            'profileFields': {},
            'socialLinks': {'instagram': 'https://instagram.com/testmember'},
            'coverUrl': '',
            'customAvatarUrl': 'https://blogger.googleusercontent.com/member-photo.jpg',
            'avatarUrl': 'https://blogger.googleusercontent.com/member-photo.jpg',
            'federationActorUpdateQueued': 0,
          }), 201);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: ProfileEditScreen(
        api: api,
        profile: const {
          'display_name': 'Test Member',
          'username': 'testmember',
          'bio': 'Building with Testagram',
          'website': 'https://testagram.site',
          'location': 'Nairobi, Kenya',
          'avatar_url': '',
          'cover_url': '',
          'profile_url': '',
          'social_links': {'instagram': '@testmember'},
          'profile_fields': {},
        },
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Change photo'));
    await tester.pumpAndSettle();
    expect(requests.any((request) => request.url.path == '/api/media'), isTrue);
    await tester.tap(find.text('member-photo.jpg'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Save profile'),
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();

    final save = requests.singleWhere((request) => request.url.path == '/api/profiles/link');
    final payload = jsonDecode(save.body) as Map<String, dynamic>;
    expect(save.method, 'POST');
    expect(payload['username'], 'testmember');
    expect(payload['displayName'], 'Test Member');
    expect(payload['avatarMediaAssetId'], 'med_profile_image_123');
    expect(payload['socialLinks'], {'instagram': 'https://instagram.com/testmember'});
    expect(requests.any((request) => request.url.path == '/api/media/upload-intent'), isFalse);
    api.close();
  });

  testWidgets('profile editor presents Testagram cover, avatar and profile fields', (tester) async {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: MockClient((_) async => http.Response('{}', 200)),
    );

    await tester.pumpWidget(MaterialApp(
      home: ProfileEditScreen(
        api: api,
        profile: const {
          'display_name': 'Test Member',
          'username': 'testmember',
          'bio': 'Building with Testagram',
          'website': 'https://testagram.site',
          'location': 'Nairobi, Kenya',
          'avatar_url': '',
          'cover_url': '',
          'avatar_key': '',
          'cover_key': '',
          'social_links': {'instagram': '@testmember'},
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Edit profile'), findsOneWidget);
    expect(find.text('Change cover'), findsOneWidget);
    expect(find.text('Change photo'), findsOneWidget);
    expect(find.text('Display name'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Bio'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Bio'), findsOneWidget);
    expect(find.text('Headline'), findsOneWidget);
    expect(find.text('Pronouns (optional)'), findsOneWidget);
    expect(find.text('Profile category'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Website'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Website'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Social links'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Social links'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Mastodon profile URL'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Mastodon profile URL'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Bluesky handle or profile URL'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Bluesky handle or profile URL'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Facebook profile URL'), 250, scrollable: find.byType(Scrollable).first);
    expect(find.text('Facebook profile URL'), findsOneWidget);
    api.close();
  });
}
