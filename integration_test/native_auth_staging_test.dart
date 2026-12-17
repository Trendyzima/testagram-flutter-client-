import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/app_config.dart';
import 'package:testagram/core/auth/native_auth_client.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/auth/auth_screen.dart';
import 'package:testagram/features/auth/identity_application_store.dart';

class _MemoryIdentityStorage implements IdentityApplicationSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const email = String.fromEnvironment('TESTAGRAM_STAGING_AUTH_EMAIL');
  const password = String.fromEnvironment('TESTAGRAM_STAGING_AUTH_PASSWORD');
  const verificationToken = String.fromEnvironment('TESTAGRAM_STAGING_VERIFICATION_TOKEN');

  testWidgets(
    'native login UI persists only refresh securely, restores after client restart and revokes on logout',
    (tester) async {
      final baseUri = AppConfig.backendOrigin;
      expect(baseUri.scheme, 'https');
      expect(baseUri.host, isNotEmpty);
      final rawApiHost = baseUri.host.toLowerCase();
      final apiHost = rawApiHost.endsWith('.')
          ? rawApiHost.substring(0, rawApiHost.length - 1)
          : rawApiHost;
      expect(
        {'api.testagram.site', 'api.flixnet.testagram.site', 'api.blueski.top', 'blueski.top', 'www.blueski.top', 'testagram.site', 'www.testagram.site', 'media.testagram.site', 'cdn.testagram.site'}
            .contains(apiHost),
        isFalse,
        reason: 'Android native auth staging test must never target a canonical production host',
      );
      expect(email, isNotEmpty, reason: 'Dedicated verified staging identity email is required');
      expect(password, isNotEmpty, reason: 'Dedicated verified staging identity password is required');

      final signedIn = ValueNotifier<bool>(false);
      var client = NativeAuthClient(baseUri: baseUri);
      await client.clearSession();
      try {
        if (verificationToken.isNotEmpty) {
          await client.verifyEmail(verificationToken, email: email);
          // Do not print the one-time token. The next real AuthScreen login
          // below proves the Backend accepted it and activated this account.
          // The secret must be cleared from the staging environment after use.
        }
        await tester.pumpWidget(
          MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: signedIn,
              builder: (context, isSignedIn, _) {
                if (isSignedIn) {
                  return const Scaffold(
                    body: Center(child: Text('Authenticated staging shell')),
                  );
                }
                return AuthScreen(
                  authClient: client,
                  onSignedIn: () => signedIn.value = true,
                  enableIdentityRegistration: false,
                  identityApplicationStore: IdentityApplicationStore(
                    storage: _MemoryIdentityStorage(),
                  ),
                );
              },
            ),
          ),
        );

        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(2));
        await tester.enterText(fields.at(0), email);
        await tester.enterText(fields.at(1), password);
        final signInButton = find.widgetWithText(FilledButton, 'Sign in');
        await tester.ensureVisible(signInButton);
        await tester.tap(signInButton);

        for (var attempt = 0; attempt < 180 && !signedIn.value; attempt++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(
          signedIn.value,
          isTrue,
          reason: 'Flutter AuthScreen must complete real Backend login and profile validation',
        );
        expect(find.text('Authenticated staging shell'), findsOneWidget);

        final originalAccess = await client.accessToken();
        expect(originalAccess, isNotNull);
        expect(originalAccess!.length, greaterThanOrEqualTo(32));

        // Closing the first client simulates process loss. The only credential
        // that survives is the opaque refresh token in Android secure storage.
        client.close();
        client = NativeAuthClient(baseUri: baseUri);
        final restoredAccess = await client.accessToken();
        expect(restoredAccess, isNotNull);
        expect(restoredAccess, isNot(originalAccess),
            reason: 'A restored session must rotate the persisted refresh credential');

        final profile = await http.get(
          baseUri.resolve('/api/me/profile'),
          headers: {'Authorization': 'Bearer $restoredAccess'},
        );
        expect(profile.statusCode, 200);
        final profileEnvelope = jsonDecode(profile.body) as Map<String, dynamic>;
        expect(profileEnvelope['ok'], isTrue);

        // Exercise authenticated publishing against the real staging Backend.
        final backend = BackendApi(
          baseUri: baseUri,
          getAccessToken: client.accessToken,
        );
        try {
          final nonce = DateTime.now().toUtc().microsecondsSinceEpoch;
          final marker = 'Testagram Android staging post $nonce';
          final created = await backend.createPost(
            content: marker,
            visibility: 'public',
            idempotencyKey: 'android-e2e-$nonce',
          );
          final createdData = created['data'] is Map
              ? Map<String, dynamic>.from(created['data'] as Map)
              : created;
          final postId = (createdData['id'] ?? '').toString();
          expect(postId, isNotEmpty,
              reason: 'Authenticated post creation must return a canonical post ID');

          final readBack = await backend.getPost(postId);
          final postData = readBack['data'] is Map
              ? Map<String, dynamic>.from(readBack['data'] as Map)
              : readBack;
          expect(postData['id']?.toString(), postId);
          expect(postData['content']?.toString(), marker);

          final feed = await backend.getHomeFeed(limit: 50, feed: 'latest');
          final feedData = feed['data'] is Map
              ? Map<String, dynamic>.from(feed['data'] as Map)
              : feed;
          final posts = feedData['posts'];
          expect(posts, isA<List>());
          expect(
            (posts as List).whereType<Map>().any(
              (post) => post['id']?.toString() == postId,
            ),
            isTrue,
            reason: 'Published post must appear in the authenticated home feed',
          );

          Future<Map<String, dynamic>> publishMediaPost({
            required String label,
            required String contentType,
            required Future<Map<String, dynamic>> Function() upload,
            bool video = false,
          }) async {
            final asset = await upload();
            final key = (asset['key'] ?? '').toString();
            expect(key, isNotEmpty,
                reason: '$label upload must return its canonical object key');
            final publicUrl = (asset['public_url'] ?? '').toString();
            expect(publicUrl, startsWith('https://'),
                reason: '$label upload must return an HTTPS public delivery URL');
            final delivered = await http
                .get(Uri.parse(publicUrl))
                .timeout(const Duration(seconds: 30));
            expect(delivered.statusCode, 200,
                reason: '$label media must be publicly deliverable after Backend verification');
            expect(
              (delivered.headers['content-type'] ?? '').toLowerCase(),
              startsWith(contentType),
              reason: '$label delivery must preserve the verified MIME type',
            );
            expect(delivered.bodyBytes, isNotEmpty);
            final createdMediaPost = await backend.createPost(
              content: 'Testagram Android staging $label post $nonce',
              visibility: 'public',
              idempotencyKey: 'android-e2e-$label-$nonce',
            );
            final createdMediaData = createdMediaPost['data'] is Map
                ? Map<String, dynamic>.from(createdMediaPost['data'] as Map)
                : createdMediaPost;
            final mediaPostId = (createdMediaData['id'] ?? '').toString();
            expect(mediaPostId, isNotEmpty);
            final attached = await backend.attachPostMedia(mediaPostId, key);
            expect(attached['ok'], isTrue,
                reason: '$label media must attach only after Backend verification');
            final mediaReadBack = await backend.getPost(mediaPostId);
            final mediaPostData = mediaReadBack['data'] is Map
                ? Map<String, dynamic>.from(mediaReadBack['data'] as Map)
                : mediaReadBack;
            expect(mediaPostData['id']?.toString(), mediaPostId);
            expect(mediaPostData['media_ids'], contains(key));
            expect(mediaPostData['media_content_types'], contains(contentType));
            if (video) {
              expect(mediaPostData['is_video'], isTrue);
            }
            return mediaPostData;
          }

          final imageBytes = base64Decode(
            'iVBORw0KGgoAAAACAAAAAggCAAAAAAAAD0lEQVR4nGNgOPEfhCAUAC3WBx3Kqk2oAAAAAElFTkSuQmCC',
          );
          final imagePost = await publishMediaPost(
            label: 'image',
            contentType: 'image/png',
            upload: () => backend.uploadPublicImage(
              name: 'android-staging-$nonce.png',
              contentType: 'image/png',
              bytes: imageBytes,
            ),
          );

          final videoBytes = base64Decode(
            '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',
          );
          final videoPost = await publishMediaPost(
            label: 'video',
            contentType: 'video/mp4',
            video: true,
            upload: () => backend.uploadPublicVideo(
              name: 'android-staging-$nonce.mp4',
              contentType: 'video/mp4',
              bytes: videoBytes,
            ),
          );

          final finalFeed = await backend.getHomeFeed(limit: 50, feed: 'latest');
          final finalFeedData = finalFeed['data'] is Map
              ? Map<String, dynamic>.from(finalFeed['data'] as Map)
              : finalFeed;
          final finalPosts = finalFeedData['posts'];
          expect(finalPosts, isA<List>());
          final visibleIds = (finalPosts as List)
              .whereType<Map>()
              .map((post) => post['id']?.toString())
              .toSet();
          expect(visibleIds, contains(postId),
              reason: 'Text post must remain visible in the authenticated feed');
          expect(visibleIds, contains(imagePost['id']?.toString()),
              reason: 'Image post must appear in the authenticated feed');
          expect(visibleIds, contains(videoPost['id']?.toString()),
              reason: 'Video post must appear in the authenticated feed');
        } finally {
          backend.close();
        }

        await client.signOut();
        expect(await client.accessToken(), isNull,
            reason: 'Sign-out must clear the persisted refresh token');
        final revokedProfile = await http.get(
          baseUri.resolve('/api/me/profile'),
          headers: {'Authorization': 'Bearer $restoredAccess'},
        );
        expect(revokedProfile.statusCode, 401,
            reason: 'The Backend must reject the access token after Flutter logout');
      } finally {
        try {
          await client.signOut();
        } catch (_) {
          await client.clearSession();
        }
        client.close();
        signedIn.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
