import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:testagram/core/main_blogger_api.dart';
import 'package:testagram/features/main_blogger/profile_avatar_studio.dart';

void main() {
  testWidgets('mobile account exposes the Blogger-owned profile photo studio', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.flixnet.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-access-token-123456789012345678901234567890',
      client: MockClient((_) async => http.Response('{}', 200)),
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProfileAvatarStudio(
          api: api,
          user: const {
            'id': 'member-1',
            'displayName': 'Test Member',
            'avatarUrl': '',
            'customAvatarUrl': '',
            'username': 'test_member',
            'bio': 'Creator',
            'website': '',
            'location': 'Nairobi, Kenya',
          },
          blogs: const [
            {'blog_id': '12345678901', 'name': 'My Blogger blog', 'role': 'ADMIN'},
          ],
          onSaved: () async {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Profile photograph'), findsOneWidget);
    expect(find.text('Choose photo'), findsOneWidget);
    expect(find.text('Blogger destination'), findsOneWidget);
    expect(find.text('Upload to Blogger'), findsNothing);
    expect(find.textContaining('Blogger stores the original media'), findsOneWidget);
    api.close();
  });

  testWidgets('profile photo studio explains when a writable Blogger blog is missing', (tester) async {
    final api = MainBloggerApi(
      baseUri: Uri.parse('https://api.flixnet.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-access-token-123456789012345678901234567890',
      client: MockClient((_) async => http.Response('{}', 200)),
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProfileAvatarStudio(
          api: api,
          user: const {'displayName': 'Test Member', 'avatarUrl': ''},
          blogs: const [],
          onSaved: () async {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Connect a writable Blogger blog before uploading a profile photo.'), findsOneWidget);
    api.close();
  });
}
