import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'package:testagram/core/main_blogger_api.dart';

void main() {
  const origin = 'https://api.blueski.top';

  test('reads the authenticated Main profile and connected Blogger blogs', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'user': {'id': 'user-1', 'email': 'creator@example.test'},
          'blogs': [{'blog_id': '12345678901', 'name': 'Creator blog', 'role': 'ADMIN'}],
          'preferredBlogId': '12345678901',
        }), 200);
      }),
    );

    final response = await api.getMe();
    expect(captured.url.path, '/api/me');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(response['user']['email'], 'creator@example.test');
    expect(response['blogs'].first['blog_id'], '12345678901');
    api.close();
  });

  test('uses Main unified public posts feed rather than the unrelated home-feed API', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({'feed': {'entry': []}}), 200);
      }),
    );

    await api.getPublicFeed();
    expect(captured.url.path, '/api/public/posts');
    expect(captured.url.queryParameters['maxResults'], '40');
    expect(captured.headers.containsKey('authorization'), isFalse);
    api.close();
  });

  test('saves a profile avatar by verified Blogger media asset ID', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'profileUrl': 'https://blueski.top/@creator',
          'customAvatarUrl': 'https://blogger.googleusercontent.com/avatar.jpg',
          'avatarUrl': 'https://blogger.googleusercontent.com/avatar.jpg',
        }), 200);
      }),
    );

    final result = await api.updateProfileLink(
      username: 'creator_123',
      bio: 'Hello',
      website: 'https://example.com',
      location: 'Nairobi, Kenya',
      avatarMediaAssetId: 'med_verified_avatar_123',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/profiles/link');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['username'], 'creator_123');
    expect(body['avatarMediaAssetId'], 'med_verified_avatar_123');
    expect(body.containsKey('avatarUrl'), isFalse);
    expect(result['customAvatarUrl'], 'https://blogger.googleusercontent.com/avatar.jpg');
    api.close();
  });

  test('publishes through Main Blogger endpoint with canonical media source reference', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'post': {'id': 'post-1', 'published': true, 'publishStatus': 'succeeded'},
        }), 200);
      }),
    );

    final response = await api.publishBloggerPost(
      blogId: '12345678901',
      title: 'Hello Blogger',
      content: '<p>Hello world</p>',
      sourceMediaAssetId: 'med_123456789012',
      idempotencyKey: 'testagram-mobile-key-1234567890',
    );

    expect(captured.url.path, '/api/posts');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(captured.headers['idempotency-key'], 'testagram-mobile-key-1234567890');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['blogId'], '12345678901');
    expect(body['sourceMediaAssetId'], 'med_123456789012');
    expect(body['draft'], false);
    expect(response['post']['publishStatus'], 'succeeded');
    api.close();
  });

  test('sends photo bytes through Main Mail2Blogger, not an object store', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_1234567890123456',
          'uploadStatus': 'processing_blogger_email',
          'provider': 'blogger-mail2blogger',
          'emailAccepted': true,
        }), 202);
      }),
    );

    final result = await api.uploadImage(
      blogId: '12345678901',
      file: XFile.fromData(Uint8List.fromList([1, 2, 3, 4]), name: 'photo.jpg', mimeType: 'image/jpeg'),
      altText: 'Test photo',
      idempotencyKey: 'mobile-stable-image-key-123456',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/media/upload');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(captured.headers['content-type'], startsWith('multipart/form-data;'));
    expect(captured.body, contains('12345678901'));
    expect(captured.body, contains('filename='));
    expect(captured.body, contains('.jpeg'));
    expect(captured.body, contains('mobile-stable-image-key-123456'));
    expect(result['idempotencyKey'], 'mobile-stable-image-key-123456');
    expect(result['provider'], 'blogger-mail2blogger');
    expect(result['uploadStatus'], 'processing_blogger_email');
    expect(result.containsKey('media'), isFalse,
        reason: 'Gmail acceptance must not be treated as verified Blogger storage.');
    expect(result['uploadStatus'], 'processing_blogger_email');
    expect(result['idempotencyKey'], isA<String>());
    api.close();
  });

  test('creates a member-owned Blogger editor upload session for video bytes', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_1234567890123456',
          'uploadStatus': 'awaiting_blogger_editor_upload',
          'postId': '98765432101',
          'binaryUploaded': false,
          'provider': 'blogger',
          'dashboardUrl': 'https://draft.blogger.com/blog/posts/12345678901',
        }), 202);
      }),
    );

    final result = await api.prepareBloggerEditorUpload(
      blogId: '12345678901',
      file: XFile.fromData(Uint8List.fromList([1, 2, 3, 4]),
        name: 'clip.mp4', mimeType: 'video/mp4'),
      mediaType: 'video',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/media/upload-session');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['blogId'], '12345678901');
    expect(body['mediaType'], 'video');
    expect(body['mimeType'], 'video/mp4');
    expect(body['filename'], 'testagram-upload.mp4');
    expect(body['bytes'], 4);
    expect(result['binaryUploaded'], isFalse);
    expect(result['provider'], 'blogger');
    expect(result['idempotencyKey'], isA<String>());
    api.close();
  });

  test('creates a Blogger editor upload session for photo bytes', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_1234567890123457',
          'uploadStatus': 'awaiting_blogger_editor_upload',
          'postId': '98765432102',
          'binaryUploaded': false,
          'provider': 'blogger',
          'dashboardUrl': 'https://draft.blogger.com/blog/posts/12345678902',
        }), 202);
      }),
    );

    final result = await api.prepareBloggerEditorUpload(
      blogId: '12345678901',
      file: XFile.fromData(Uint8List.fromList([1, 2, 3]),
        name: 'photo.jpg', mimeType: 'image/jpeg'),
      mediaType: 'image',
      idempotencyKey: 'testagram-profile-media-session-123456',
    );

    expect(captured.url.path, '/api/media/upload-session');
    expect((jsonDecode(captured.body) as Map<String, dynamic>)['idempotencyKey'],
        'testagram-profile-media-session-123456');
    expect(result['idempotencyKey'], 'testagram-profile-media-session-123456');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['mediaType'], 'image');
    expect(body['mimeType'], 'image/jpeg');
    expect(body['filename'], 'testagram-upload.jpeg');
    expect(result['binaryUploaded'], isFalse);
    api.close();
  });

  test('keeps direct Mail2Blogger limits separate from the larger Blogger editor limit', () {
    expect(
      MainBloggerApi.supportsDirectMail2BloggerImage(3 * 1024 * 1024, 'image/jpeg'),
      isTrue,
    );
    expect(
      MainBloggerApi.supportsDirectMail2BloggerImage(3 * 1024 * 1024 + 1, 'image/jpeg'),
      isFalse,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(3 * 1024 * 1024 + 1, 'image/jpeg'),
      isTrue,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(15 * 1024 * 1024, 'image/webp'),
      isTrue,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(15 * 1024 * 1024 + 1, 'image/avif'),
      isFalse,
    );
    expect(
      MainBloggerApi.supportsBloggerEditorImage(1024, 'image/svg+xml'),
      isFalse,
    );
  });

  test('creates a Blogger editor session for an image larger than 3 MB', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'uploadId': 'mup_largeimage123456',
          'uploadStatus': 'awaiting_blogger_editor_upload',
          'postId': '98765432101',
          'binaryUploaded': false,
          'provider': 'blogger',
          'dashboardUrl': 'https://draft.blogger.com/blog/posts/12345678901',
        }), 202);
      }),
    );

    final result = await api.prepareBloggerEditorUpload(
      blogId: '12345678901',
      file: XFile.fromData(
        Uint8List(4 * 1024 * 1024),
        name: 'large-photo.webp',
        mimeType: 'image/webp',
      ),
      mediaType: 'image',
    );

    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/media/upload-session');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['blogId'], '12345678901');
    expect(body['mediaType'], 'image');
    expect(body['mimeType'], 'image/webp');
    expect(body['bytes'], 4 * 1024 * 1024);
    expect(result['uploadStatus'], 'awaiting_blogger_editor_upload');
    expect(result['binaryUploaded'], isFalse);
    expect(result['idempotencyKey'], isA<String>());
    api.close();
  });

  test('syncs Blogger media draft through Main reconciliation route', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async => 'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'post': {'id': '98765432101', 'status': 'DRAFT'},
          'media': {'registeredVideos': []},
        }), 200);
      }),
    );

    await api.syncBloggerDraft(blogId: '12345678901', postId: '98765432101', status: 'DRAFT');
    expect(captured.url.path, '/api/media/draft-sync');
    expect(jsonDecode(captured.body), {
      'blogId': '12345678901',
      'postId': '98765432101',
      'status': 'DRAFT',
    });
    api.close();
  });

  test('refreshes every connected Blogger blog through the Main Worker', () async {
    late http.Request captured;
    final api = MainBloggerApi(
      baseUri: Uri.parse(origin),
      getAccessToken: ({bool forceRefresh = false}) async =>
          'mobile-access-token-123456789012345678901234567890123456',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'onboardingStatus': 'connected',
          'blogs': [
            {'blog_id': '12345678901', 'name': 'Creator one', 'role': 'ADMIN'},
            {'blog_id': '12345678902', 'name': 'Creator two', 'role': 'AUTHOR'},
          ],
        }), 200);
      }),
    );

    final result = await api.refreshConnectedBlogs();
    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/blogs/refresh');
    expect(captured.headers['authorization'], startsWith('Bearer '));
    expect(result['onboardingStatus'], 'connected');
    expect(result['blogs'], hasLength(2));
    api.close();
  });

}
