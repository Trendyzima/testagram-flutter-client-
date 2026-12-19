import 'dart:async';
import 'dart:convert';

import 'blogger_video_social_api.dart';
import 'package:testagram_api/testagram_api.dart';

import 'package:crypto/crypto.dart';

import 'money/kes_amount.dart';

import 'package:http/http.dart' as http;

class PostSubmissionResult {
  const PostSubmissionResult({required this.body, required this.statusCode});
  final Map<String, dynamic> body;
  final int statusCode;
  bool get awaitingReview => statusCode == 202;
}

class PrivateMediaAccess {
  const PrivateMediaAccess({required this.url, required this.authorization, required this.expiresAt});
  final Uri url;
  final String authorization;
  final DateTime expiresAt;
  Map<String, String> get headers => {'Authorization': authorization};
}

class BackendApi implements BloggerVideoSocialApi {
  BackendApi({
    required this.baseUri,
    required this.getAccessToken,
    http.Client? client,
  }) : _client = client ?? http.Client() {
    _socialApi = TestagramApiClient(
      baseUri: baseUri,
      tokenProvider: () => getAccessToken(forceRefresh: false),
      refreshTokenProvider: () => getAccessToken(forceRefresh: true),
      httpClient: _client,
    );
  }

  final Uri baseUri;
  /// Testagram-native session provider. Access tokens remain in memory.
  final Future<String?> Function({bool forceRefresh}) getAccessToken;
  final http.Client _client;
  late final TestagramApiClient _socialApi;

  Future<Map<String, dynamic>> getBookmarkedPosts({
    int limit = 20,
    String? cursor,
  }) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/social/bookmarks').replace(queryParameters: {
        'limit': '$limit',
        if (cursor != null && cursor.isNotEmpty) 'before': cursor,
      }),
    );
  }

  Future<Map<String, dynamic>> getHomeFeed({
    int limit = 20,
    String? cursor,
    bool followingOnly = false,
    bool videoOnly = false,
    String? feed,
    String? listId,
  }) async {
    final normalizedFeed = feed?.trim().toLowerCase();
    final normalizedListId = listId?.trim().toLowerCase();
    if (normalizedListId != null &&
        normalizedListId.isNotEmpty &&
        !_isCanonicalAccountId(normalizedListId)) {
      throw ArgumentError.value(listId, 'listId', 'Invalid Testagram List UUID');
    }
    final uri = baseUri.resolve('/api/feed/home').replace(queryParameters: {
      'limit': '$limit',
      if (cursor != null && cursor.isNotEmpty) 'before': cursor,
      if (normalizedFeed != null && normalizedFeed.isNotEmpty) 'feed': normalizedFeed,
      if (followingOnly) 'following_only': 'true',
      if (videoOnly) 'video_only': 'true',
      if (normalizedListId != null && normalizedListId.isNotEmpty)
        'list_id': normalizedListId,
    });
    return _request('GET', uri);
  }

  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) =>
      _request(
        'GET',
        baseUri.resolve('/api/knowledge/topics').replace(queryParameters: {
          'limit': '$limit',
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
          if (after != null && after.isNotEmpty) 'after': after,
        }),
      );

  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) =>
      _request('GET', baseUri.resolve('/api/knowledge/topics/${Uri.encodeComponent(slug)}'));

  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) =>
      _request('POST', baseUri.resolve('/api/knowledge/topics/${Uri.encodeComponent(slug)}/follow'));

  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) =>
      _request('DELETE', baseUri.resolve('/api/knowledge/topics/${Uri.encodeComponent(slug)}/follow'));

  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) =>
      _request(
        'GET',
        baseUri.resolve(
          topicSlug == null || topicSlug.isEmpty
              ? '/api/knowledge/questions'
              : '/api/knowledge/topics/${Uri.encodeComponent(topicSlug)}/questions',
        ).replace(queryParameters: {
          'limit': '$limit',
          'status': status,
          if (mine) 'mine': 'true',
          if (following) 'following': 'true',
          if (topicsFollowing) 'topics_following': 'true',
          if (before != null && before.isNotEmpty) 'before': before,
        }),
      );

  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/knowledge/questions'),
        body: {
          'title': title,
          'body': body,
          'visibility': visibility,
          'language': language,
          if (topicSlugs.isNotEmpty) 'topic_slugs': topicSlugs,
        },
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) =>
      _request('GET', baseUri.resolve('/api/knowledge/questions/$questionId'));

  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/knowledge/questions/$questionId/answers'),
        body: {'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/knowledge/questions/$questionId/answers/$answerId/accept'),
      );

  Future<Map<String, dynamic>> getSocialSuggestions({int limit = 8}) =>
      _request('GET', baseUri.resolve('/api/social/suggestions').replace(
        queryParameters: {'limit': '$limit'},
      ));

  Future<Map<String, dynamic>> getSocialLists() =>
      _request('GET', baseUri.resolve('/api/social/lists'));

  Future<Map<String, dynamic>> createSocialList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/social/lists'),
        body: {
          'name': name,
          'description': description,
          'visibility': visibility,
        },
      );

  Future<Map<String, dynamic>> getSocialList(String listId) =>
      _request('GET', baseUri.resolve('/api/social/lists/$listId'));

  Future<Map<String, dynamic>> updateSocialListPin(
    String listId, {
    required bool pinned,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/social/lists/$listId/pin'),
        body: {'pinned': pinned},
      );

  Future<Map<String, dynamic>> getSocialListMembers(String listId) =>
      _request('GET', baseUri.resolve('/api/social/lists/$listId/members'));

  Future<Map<String, dynamic>> addSocialListMember({
    required String listId,
    required String userId,
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/social/lists/$listId/members'),
        body: {'user_id': userId},
      );

  Future<Map<String, dynamic>> removeSocialListMember({
    required String listId,
    required String userId,
  }) =>
      _request(
        'DELETE',
        baseUri.resolve('/api/social/lists/$listId/members/$userId'),
      );

  Future<Map<String, dynamic>> deleteSocialList(String listId) =>
      _request('DELETE', baseUri.resolve('/api/social/lists/$listId'));

  // Private drafts are always scoped by the Backend to the authenticated owner.
  Future<Map<String, dynamic>> getSocialDrafts() =>
      _request('GET', baseUri.resolve('/api/social/drafts'));

  Future<Map<String, dynamic>> createSocialDraft({
    required String clientDraftId,
    required String content,
    String visibility = 'public',
    List<String> mediaKeys = const [],
    Map<String, dynamic> pollPayload = const {},
  }) {
    final id = clientDraftId.trim();
    if (id.length < 8 || id.length > 128) {
      throw ArgumentError.value(clientDraftId, 'clientDraftId', 'Draft idempotency key must contain 8 to 128 characters');
    }
    return _request('POST', baseUri.resolve('/api/social/drafts'), body: {
      'client_draft_id': id,
      'content': content,
      'visibility': visibility,
      'media_keys': mediaKeys,
      'poll_payload': pollPayload,
    });
  }

  Future<Map<String, dynamic>> getSocialDraft(String draftId) {
    final id = draftId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(draftId, 'draftId', 'Invalid Testagram Draft UUID');
    return _request('GET', baseUri.resolve('/api/social/drafts/${Uri.encodeComponent(id)}'));
  }

  Future<Map<String, dynamic>> updateSocialDraft({
    required String draftId,
    required String content,
    String visibility = 'public',
    List<String> mediaKeys = const [],
    Map<String, dynamic> pollPayload = const {},
  }) {
    final id = draftId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(draftId, 'draftId', 'Invalid Testagram Draft UUID');
    return _request('PUT', baseUri.resolve('/api/social/drafts/${Uri.encodeComponent(id)}'), body: {
      'content': content,
      'visibility': visibility,
      'media_keys': mediaKeys,
      'poll_payload': pollPayload,
    });
  }

  Future<Map<String, dynamic>> deleteSocialDraft(String draftId) {
    final id = draftId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(draftId, 'draftId', 'Invalid Testagram Draft UUID');
    return _request('DELETE', baseUri.resolve('/api/social/drafts/${Uri.encodeComponent(id)}'));
  }

  Future<Map<String, dynamic>> getSocialStories() =>
      _request('GET', baseUri.resolve('/api/social/stories'));

  Future<Map<String, dynamic>> createSocialStory({
    required String clientStoryId,
    required String mediaKey,
    String caption = '',
    String visibility = 'followers',
  }) {
    final id = clientStoryId.trim();
    if (id.length < 8 || id.length > 128) {
      throw ArgumentError.value(clientStoryId, 'clientStoryId', 'Story idempotency key must contain 8 to 128 characters');
    }
    final normalizedMediaKey = mediaKey.trim();
    final mediaParts = normalizedMediaKey.split('/');
    final validMediaKey = mediaParts.length == 3 &&
        mediaParts[0] == 'users' &&
        mediaParts[1].isNotEmpty &&
        mediaParts[2].length == 32 &&
        RegExp(r'^[0-9a-f]{32}$').hasMatch(mediaParts[2]);
    if (!validMediaKey) {
      throw ArgumentError.value(mediaKey, 'mediaKey', 'Story media key must use the private users/<owner>/<32-character-hex-key> format');
    }
    if (visibility != 'public' && visibility != 'followers') {
      throw ArgumentError.value(visibility, 'visibility', 'Story visibility must be public or followers');
    }
    if (caption.runes.length > 1000) {
      throw ArgumentError.value(caption, 'caption', 'Story caption must not exceed 1000 characters');
    }
    return _request('POST', baseUri.resolve('/api/social/stories'), body: {
      'client_story_id': id,
      'media_key': normalizedMediaKey,
      'caption': caption,
      'visibility': visibility,
    });
  }

  Future<Map<String, dynamic>> getSocialStory(String storyId) {
    final id = storyId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(storyId, 'storyId', 'Invalid Testagram Story UUID');
    return _request('GET', baseUri.resolve('/api/social/stories/${Uri.encodeComponent(id)}'));
  }

  Future<Map<String, dynamic>> deleteSocialStory(String storyId) {
    final id = storyId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(storyId, 'storyId', 'Invalid Testagram Story UUID');
    return _request('DELETE', baseUri.resolve('/api/social/stories/${Uri.encodeComponent(id)}'));
  }

  Future<Map<String, dynamic>> recordSocialStoryView(String storyId) {
    final id = storyId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(storyId, 'storyId', 'Invalid Testagram Story UUID');
    return _request('POST', baseUri.resolve('/api/social/stories/${Uri.encodeComponent(id)}/views'));
  }

  Future<Map<String, dynamic>> reactToSocialStory(String storyId, {required String reaction}) {
    final id = storyId.trim().toLowerCase();
    final value = reaction.trim();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(storyId, 'storyId', 'Invalid Testagram Story UUID');
    if (value.isEmpty || value.runes.length > 32) {
      throw ArgumentError.value(reaction, 'reaction', 'Story reaction must contain 1 to 32 characters');
    }
    return _request('PUT', baseUri.resolve('/api/social/stories/${Uri.encodeComponent(id)}/reaction'), body: {'reaction': value});
  }

  Future<Map<String, dynamic>> removeSocialStoryReaction(String storyId) {
    final id = storyId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(storyId, 'storyId', 'Invalid Testagram Story UUID');
    return _request('DELETE', baseUri.resolve('/api/social/stories/${Uri.encodeComponent(id)}/reaction'));
  }

  Future<Map<String, dynamic>> createModerationAppeal({
    required String actionId,
    required String reason,
  }) {
    final id = actionId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(actionId, 'actionId', 'Invalid moderation action UUID');
    if (reason.trim().runes.length < 8 || reason.trim().runes.length > 2000) {
      throw ArgumentError.value(reason, 'reason', 'Appeal reason must contain 8 to 2000 characters');
    }
    return _request('POST', baseUri.resolve('/api/social/moderation/appeals'), body: {
      'action_id': id,
      'reason': reason.trim(),
    });
  }

  Future<Map<String, dynamic>> getModerationAppealStatus(String appealId) {
    final id = appealId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) throw ArgumentError.value(appealId, 'appealId', 'Invalid moderation appeal UUID');
    return _request('GET', baseUri.resolve('/api/social/moderation/appeals/${Uri.encodeComponent(id)}'));
  }

  Future<Map<String, dynamic>> getThreads({int limit = 20, String? cursor, String tab = 'for-you'}) =>
      _request('GET', baseUri.resolve('/api/threads').replace(queryParameters: {
        'tab': tab,
        'limit': '$limit',
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      }));

  Future<Map<String, dynamic>> createThread(String body, {String visibility = 'public'}) =>
      _request('POST', baseUri.resolve('/api/threads'),
          body: {'body': body, 'visibility': visibility});

  /// Backwards-compatible public image upload helper.
  Future<Map<String, dynamic>> uploadPublicImage({
    required String name,
    required String contentType,
    required List<int> bytes,
  }) => uploadPostImage(
        name: name,
        contentType: contentType,
        bytes: bytes,
        visibility: 'public',
      );

  /// Uploads a verified image for a post's exact audience. Restricted posts
  /// use private storage and never receive a public object URL.
  Future<Map<String, dynamic>> uploadPostImage({
    required String name,
    required String contentType,
    required List<int> bytes,
    required String visibility,
  }) => _uploadPostMedia(
        name: name,
        contentType: contentType,
        bytes: bytes,
        visibility: visibility,
        allowedTypes: const {
          'image/jpeg',
          'image/png',
          'image/webp',
          'image/gif',
          'image/avif',
        },
        mediaLabel: 'Image',
      );

  /// Backwards-compatible public video upload helper.
  Future<Map<String, dynamic>> uploadPublicVideo({
    required String name,
    required String contentType,
    required List<int> bytes,
  }) => uploadPostVideo(
        name: name,
        contentType: contentType,
        bytes: bytes,
        visibility: 'public',
      );

  /// Uploads a verified MP4/WebM clip for a post's exact audience.
  Future<Map<String, dynamic>> uploadPostVideo({
    required String name,
    required String contentType,
    required List<int> bytes,
    required String visibility,
  }) => _uploadPostMedia(
        name: name,
        contentType: contentType,
        bytes: bytes,
        visibility: visibility,
        allowedTypes: const {'video/mp4', 'video/webm'},
        mediaLabel: 'Video',
      );

  Future<Map<String, dynamic>> _uploadPostMedia({
    required String name,
    required String contentType,
    required List<int> bytes,
    required String visibility,
    required Set<String> allowedTypes,
    required String mediaLabel,
  }) async {
    const allowedVisibility = {'public', 'followers', 'private'};
    if (!allowedVisibility.contains(visibility)) {
      throw ArgumentError.value(visibility, 'visibility', 'Unsupported post visibility');
    }
    // Backend media storage has public/private namespaces; followers-only
    // posts use private objects and rely on Backend viewer authorization.
    final mediaVisibility = visibility == 'public' ? 'public' : 'private';
    final normalizedType = contentType.toLowerCase().trim();
    if (!allowedTypes.contains(normalizedType)) {
      throw BackendApiException('Unsupported $mediaLabel content type.');
    }
    if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
      throw BackendApiException('$mediaLabel files must be between 1 byte and 20 MiB.');
    }

    final intent = await _request(
      'POST',
      baseUri.resolve('/api/media/upload-intent'),
      body: {
        'name': name,
        'content_type': normalizedType,
        'visibility': mediaVisibility,
        'size_bytes': bytes.length,
      },
    );
    final rawData = intent['data'];
    if (rawData is! Map) {
      throw const BackendApiException('The server did not return a valid upload intent.');
    }
    final data = Map<String, dynamic>.from(rawData);
    final key = (data['key'] ?? '').toString();
    final uploadUrl = (data['url'] ?? '').toString();
    if (key.isEmpty || uploadUrl.isEmpty) {
      throw const BackendApiException('The server returned an incomplete upload intent.');
    }

    final request = http.Request('PUT', baseUri.resolve(uploadUrl))
      ..headers.addAll(await _headers())
      ..headers['Content-Type'] = normalizedType
      ..bodyBytes = bytes;
    try {
      final streamed = await _client.send(request).timeout(const Duration(seconds: 120));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        final response = await http.Response.fromStream(streamed);
        _decodeObject(response);
        throw BackendApiException('$mediaLabel upload failed with status ${streamed.statusCode}.',
            statusCode: streamed.statusCode);
      }
    } on TimeoutException {
      throw BackendApiException(
        '$mediaLabel upload timed out. Check your connection and try again.',
      );
    } on http.ClientException {
      throw BackendApiException(
        'Could not upload the $mediaLabel. Check your connection.',
      );
    }

    final checksum = sha256.convert(bytes).toString();
    // Do not expose a pending object as ready. The Backend verifies the
    // primary object and its independent replica before attachment.
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (true) {
      late final Map<String, dynamic> completed;
      try {
        completed = await _request(
          'POST',
          baseUri.resolve('/api/media/complete'),
          body: {
            'key': key,
            'visibility': mediaVisibility,
            'content_type': normalizedType,
            'checksum_sha256': checksum,
          },
        );
      } on BackendApiException catch (error) {
        if ((error.statusCode == 502 || error.statusCode == 503) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        rethrow;
      }

      final asset = completed['data'];
      if (asset is! Map) {
        throw const BackendApiException('The server did not confirm the uploaded media.');
      }
      final result = Map<String, dynamic>.from(asset);
      final state = (result['status'] ?? '').toString();
      if (state == 'ready') return result;
      if (state != 'replication_pending') {
        throw const BackendApiException('The uploaded media did not reach a valid ready state.');
      }
      if (!DateTime.now().isBefore(deadline)) {
        throw BackendApiException(
          'The $mediaLabel is still being replicated. Retry; it has not been attached or published.',
          statusCode: 503,
        );
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// Attaches an already verified public media asset to an owned main-feed post.
  /// The Backend checks asset ownership, readiness, visibility and post ownership.
  Future<Map<String, dynamic>> attachPostMedia(String postId, String key) =>
      _request(
        'POST',
        baseUri.resolve('/api/media/attach'),
        body: {'key': key, 'post_id': postId},
      );

  Future<Map<String, dynamic>> attachThreadMedia(String threadId, String key) =>
      _request(
        'POST',
        baseUri.resolve('/api/threads/$threadId/media'),
        body: {'key': key},
      );

  /// Fetch a short-lived viewer-bound assertion for one ready private object.
  /// Use headers for every image, video, HLS manifest, segment and key request.
  /// Never persist the assertion or put it in a URL.
  Future<PrivateMediaAccess> getPrivateMediaAccess(String key) async {
    if (!RegExp(r'^users/[A-Za-z0-9._-]{1,128}/[a-f0-9]{32}$').hasMatch(key)) {
      throw ArgumentError.value(key, 'key', 'Invalid private media object key');
    }
    final response = await _request('POST', baseUri.resolve('/api/media/cdn-download-url'), body: {'key': key});
    final rawData = response['data'];
    if (rawData is! Map) throw const BackendApiException('The server did not return private media authorization.');
    final data = Map<String, dynamic>.from(rawData);
    final uri = Uri.tryParse((data['url'] ?? '').toString());
    final authorization = (data['authorization'] ?? '').toString();
    final expiresAt = DateTime.tryParse((data['expires_at'] ?? '').toString())?.toUtc();
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.hasQuery || uri.hasFragment ||
        !uri.path.endsWith('/$key') || !authorization.startsWith('Bearer v1.') ||
        authorization.length > 8192 || expiresAt == null || !expiresAt.isAfter(DateTime.now().toUtc())) {
      throw const BackendApiException('The server returned invalid or expired private media authorization.');
    }
    return PrivateMediaAccess(url: uri, authorization: authorization, expiresAt: expiresAt);
  }
  Future<Map<String, dynamic>> deleteMedia(String key) =>
      _request('POST', baseUri.resolve('/api/media/delete'), body: {'key': key});

  Future<Map<String, dynamic>> toggleThreadLike(String threadId) =>
      _request('POST', baseUri.resolve('/api/threads/$threadId/likes/toggle'));

  Future<Map<String, dynamic>> toggleThreadRepost(String threadId) =>
      _request('POST', baseUri.resolve('/api/threads/$threadId/reposts/toggle'));

  Future<Map<String, dynamic>> toggleThreadBookmark(String threadId) =>
      _request('POST', baseUri.resolve('/api/threads/$threadId/bookmarks/toggle'));

  /// Loads a single post through the Backend's privacy-filtered read route.
  /// Publishes a canonical main-feed post. The Backend enforces moderation,
  /// visibility, idempotency and durable federation outbox delivery.
  Future<Map<String, dynamic>> createPost({
    required String content,
    String visibility = 'public',
    required String idempotencyKey,
  }) async => (await createPostSubmission(
        content: content,
        visibility: visibility,
        idempotencyKey: idempotencyKey,
      )).body;

  Future<PostSubmissionResult> createPostSubmission({
    required String content,
    String visibility = 'public',
    required String idempotencyKey,
  }) async {
    final normalized = content.trim();
    const allowedVisibility = {'public', 'followers', 'private'};
    if (normalized.isEmpty || normalized.runes.length > 5000) {
      throw ArgumentError.value(content, 'content', 'Post must contain 1-5000 characters');
    }
    if (!allowedVisibility.contains(visibility)) {
      throw ArgumentError.value(visibility, 'visibility', 'Unsupported post visibility');
    }
    if (!RegExp(r'^[A-Za-z0-9._:-]{8,128}$').hasMatch(idempotencyKey)) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey', 'Invalid idempotency key');
    }
    var statusCode = 0;
    final body = await _request(
      'POST',
      baseUri.resolve('/api/social/posts'),
      body: {'content': normalized, 'visibility': visibility},
      extraHeaders: {'Idempotency-Key': idempotencyKey},
      onResponseStatus: (value) => statusCode = value,
    );
    return PostSubmissionResult(body: body, statusCode: statusCode);
  }

  /// Returns only the current member's connected, writable Blogger blogs.
  /// Main applies ownership and role filtering; no platform-owned blog is exposed.
  Future<List<Map<String, dynamic>>> getConnectedBloggerBlogs() async {
    final response = await _request('GET', baseUri.resolve('/api/me'));
    final raw = response['blogs'];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((value) => Map<String, dynamic>.from(value))
        .where((blog) {
          final id = (blog['blog_id'] ?? blog['blogId'] ?? '').toString().trim();
          final role = (blog['role'] ?? '').toString().toUpperCase();
          return id.isNotEmpty && (role == 'ADMIN' || role == 'AUTHOR');
        }).toList(growable: false);
  }

  /// Publishes a real quote post through the member's own Blogger blog.
  /// The quote relationship is persisted by Main only after Blogger confirms
  /// the canonical post URL; this is not a repost toggle.
  Future<Map<String, dynamic>> publishBloggerQuote({
    required String blogId,
    required String originalPostKey,
    required String originalTitle,
    required String originalAuthor,
    required String content,
    required String idempotencyKey,
  }) {
    final normalizedBlogId = blogId.trim();
    final normalizedPostKey = originalPostKey.trim();
    final normalizedTitle = originalTitle.trim();
    final normalizedAuthor = originalAuthor.trim();
    final normalizedContent = content.trim();
    if (!RegExp(r'^\\d{5,30}
      throw ArgumentError.value(blogId, 'blogId', 'Invalid connected Blogger blog');
    }
    final originalUri = Uri.tryParse(normalizedPostKey);
    if (normalizedPostKey.length > 2048 ||
        originalUri == null ||
        !const {'http', 'https'}.contains(originalUri.scheme) ||
        originalUri.host.isEmpty ||
        originalUri.userInfo.isNotEmpty) {
      throw ArgumentError.value(originalPostKey, 'originalPostKey', 'Invalid canonical post URL');
    }
    if (normalizedTitle.isEmpty || normalizedTitle.length > 300 ||
        normalizedAuthor.isEmpty || normalizedAuthor.length > 160) {
      throw ArgumentError('The original post title and author are required for a quote.');
    }
    if (normalizedContent.isEmpty || normalizedContent.runes.length > 5000) {
      throw ArgumentError.value(content, 'content', 'Quote must contain 1-5,000 characters');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{16,128}
    final id = reviewId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(reviewId, 'reviewId', 'Invalid pre-publication review UUID');
    }
    return _request('GET', baseUri.resolve('/api/social/moderation/reviews/${Uri.encodeComponent(id)}'));
  }

  /// Resolves a canonical Blogger, native Testagram or public-video metadata post
  /// through Main's privacy-filtered detail endpoint.
  Future<Map<String, dynamic>> getPost(String postId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/posts').replace(queryParameters: {'postKey': postId}),
    );
    final raw = response['post'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid post detail response.');
    }
    final post = Map<String, dynamic>.from(raw);
    final html = (post['content'] ?? '').toString();
    final content = html
        .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ').trim();
    return {
      'data': {
        ...post,
        'content': content,
        'image_url': (post['image_url'] ?? '').toString(),
        'profiles': post['profiles'] is Map
            ? Map<String, dynamic>.from(post['profiles'] as Map)
            : <String, dynamic>{},
      },
    };
  }

  /// Main records views against canonical post keys with daily viewer de-duplication.
  Future<Map<String, dynamic>> recordPostView(String postId) =>
      _request('POST', baseUri.resolve('/api/post-views'),
          body: {'postKeys': [postId]});

  Future<Map<String, dynamic>> getPostInteractionSummary(String postId) async {
    final payload = await getFeedEngagement([postId]);
    final rawData = payload['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : payload;
    final rawReactions = data['reactions'];
    final rawReposts = data['reposts'];
    final rawQuotes = data['quotes'];
    final reaction = rawReactions is Map && rawReactions[postId] is Map
        ? Map<String, dynamic>.from(rawReactions[postId] as Map)
        : <String, dynamic>{};
    final repost = rawReposts is Map && rawReposts[postId] is Map
        ? Map<String, dynamic>.from(rawReposts[postId] as Map)
        : <String, dynamic>{};
    final quote = rawQuotes is Map && rawQuotes[postId] is Map
        ? Map<String, dynamic>.from(rawQuotes[postId] as Map)
        : <String, dynamic>{};
    var bookmarked = false;
    try {
      final saved = await _request('GET', baseUri.resolve('/api/bookmarks'));
      final rows = saved['bookmarks'];
      bookmarked = rows is List && rows.any((row) =>
          row is Map && row['post_key']?.toString() == postId);
    } on BackendApiException catch (error) {
      if (error.statusCode != 401 && error.statusCode != 403) rethrow;
    }
    return {
      'data': {
        'likes': reaction['count'] ?? 0,
        'is_liked': reaction['liked'] == true,
        'reposts': repost['count'] ?? 0,
        'is_reposted': repost['reposted'] == true,
        'quotes': quote['count'] ?? 0,
        'is_bookmarked': bookmarked,
      },
    };
  }

  Future<Map<String, dynamic>> reactToPost(String postId, {String emoji = '❤️'}) =>
      _socialApi.setPostLiked(postId, liked: true);

  Future<Map<String, dynamic>> removePostReaction(String postId) =>
      _socialApi.setPostLiked(postId, liked: false);

  Future<Map<String, dynamic>> repostPost(String postId, {String quote = ''}) =>
      _socialApi.setPostReposted(postId, reposted: true);

  Future<Map<String, dynamic>> removePostRepost(String postId) =>
      _socialApi.setPostReposted(postId, reposted: false);

  Future<Map<String, dynamic>> bookmarkPost(String postId) =>
      _request('POST', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> removePostBookmark(String postId) =>
      _request('DELETE', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> listPostReplies(String postId, {int limit = 50}) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _socialApi.getPostComments(postId);
    final raw = response['comments'];
    final items = raw is List
        ? raw.whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'content': row['body'] ?? row['content'] ?? ''};
          }).take(limit).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': items}};
  }

  Future<Map<String, dynamic>> listPostInteractions(
    String postId, {
    required String kind,
    int limit = 100,
  }) async {
    if (!const {'likes', 'reposts', 'quotes'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Unsupported post interaction kind');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/post-interactions').replace(queryParameters: {
        'postKey': postId,
        'kind': kind,
        'limit': '$limit',
      }),
    );
    return {'data': response};
  }

  Future<Map<String, dynamic>> createPostReply(String postId, String content) =>
      _socialApi.createPostComment(postId, content);

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _socialApi.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      );

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _socialApi.resolvePublicBloggerVideo(postKey);

  /// Reads Testagram engagement for canonical Blogger post URLs as well as native posts.
  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) =>
      _socialApi.getFeedEngagement(postKeys);

  /// Sets a like against the canonical post key used by the unified social feed.
  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _socialApi.setPostLiked(postKey, liked: liked);

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _socialApi.setPostReposted(postKey, reposted: reposted);

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _socialApi.getPostComments(postKey);

  @override
  Future<Map<String, dynamic>> createPostComment(String postKey, String body) =>
      _socialApi.createPostComment(postKey, body);

  /// Returns public hashtag topics ordered by distinct-post volume over seven days.
  Future<Map<String, dynamic>> getTrendingHashtags({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/trending').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Returns globally trending public discussion words from the last seven days.
  Future<Map<String, dynamic>> getTrendingWords({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/trends/words').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Loads a privacy-filtered, cursor-paginated hashtag timeline.
  Future<Map<String, dynamic>> getHashtagTimeline(
    String tag, {
    int limit = 20,
    String? cursor,
  }) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}').replace(
        queryParameters: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'before': cursor,
        },
      ),
    );
  }

  /// Follows a hashtag as a private viewer-interest signal for Explore.
  Future<Map<String, dynamic>> followHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'POST',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
      body: const {},
    );
  }

  /// Removes the current viewer's hashtag-interest signal.
  Future<Map<String, dynamic>> unfollowHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'DELETE',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
    );
  }

  String _normalizeHashtag(String tag) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    return normalized;
  }

  Future<Map<String, dynamic>> search({
    required String query,
    String kind = 'all',
    int limit = 20,
    String? from,
    String? since,
    String? until,
    String? language,
    String sort = 'latest',
    bool mediaOnly = false,
    bool videoOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/search').replace(queryParameters: {
        'q': query,
        'kind': kind,
        'limit': '$limit',
        'sort': sort,
        if (from != null && from.trim().isNotEmpty)
          'from': from.trim().replaceFirst(RegExp(r'^@'), ''),
        if (since != null && since.trim().isNotEmpty) 'since': since.trim(),
        if (until != null && until.trim().isNotEmpty) 'until': until.trim(),
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim().toLowerCase(),
        if (mediaOnly) 'media_only': 'true',
        if (videoOnly) 'video_only': 'true',
      }));

  Future<Map<String, dynamic>> listPolls({int limit = 20, int offset = 0}) =>
      _request('GET', baseUri.resolve('/api/social/polls').replace(queryParameters: {
        'limit': '$limit',
        'offset': '$offset',
      }));

  Future<Map<String, dynamic>> getPoll(String pollId) =>
      _request('GET', baseUri.resolve('/api/social/polls/$pollId'));

  Future<Map<String, dynamic>> createPoll({
    required String question,
    String description = '',
    required List<String> options,
    DateTime? endsAt,
    String mediaObjectKey = '',
  }) =>
      _request('POST', baseUri.resolve('/api/social/polls'), body: {
        'question': question,
        'description': description,
        'options': options,
        if (endsAt != null) 'ends_at': endsAt.toUtc().toIso8601String(),
        if (mediaObjectKey.isNotEmpty) 'media_object_key': mediaObjectKey,
      });

  Future<Map<String, dynamic>> votePoll(String pollId, String optionId) =>
      _request('POST', baseUri.resolve('/api/social/polls/$pollId/vote'),
          body: {'option_id': optionId});

  Future<Map<String, dynamic>> getMyNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/notification-preferences'));

  Future<Map<String, dynamic>> updateMyNotificationPreferences({
    bool? pushSocialEnabled,
    bool? pushWalletEnabled,
    bool? pushMessagesEnabled,
    bool? pushCommerceEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/notification-preferences'),
        body: {
          if (pushSocialEnabled != null) 'push_social_enabled': pushSocialEnabled,
          if (pushWalletEnabled != null) 'push_wallet_enabled': pushWalletEnabled,
          if (pushMessagesEnabled != null) 'push_messages_enabled': pushMessagesEnabled,
          if (pushCommerceEnabled != null) 'push_commerce_enabled': pushCommerceEnabled,
        },
      );

  /// Registers or refreshes this authenticated account's provider token.
  /// The Backend encrypts the token and never returns it in API responses.
  Future<Map<String, dynamic>> registerPushDevice({
    required String platform,
    required String provider,
    required String token,
  }) {
    final normalizedPlatform = platform.trim().toLowerCase();
    final normalizedProvider = provider.trim().toLowerCase();
    final normalizedToken = token;
    if (!const {'android', 'ios'}.contains(normalizedPlatform) ||
        (normalizedPlatform == 'android' && normalizedProvider != 'fcm') ||
        (normalizedPlatform == 'ios' &&
            !const {'fcm', 'apns'}.contains(normalizedProvider)) ||
        normalizedToken.length < 32 ||
        normalizedToken.length > 4096 ||
        normalizedToken != normalizedToken.trim() ||
        RegExp(r'\s').hasMatch(normalizedToken)) {
      throw ArgumentError('Invalid push device registration.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/me/push-devices'),
      body: {
        'platform': normalizedPlatform,
        'provider': normalizedProvider,
        'token': normalizedToken,
      },
    );
  }

  Future<Map<String, dynamic>> listPushDevices() =>
      _request('GET', baseUri.resolve('/api/me/push-devices'));

  Future<Map<String, dynamic>> revokePushDevice(String deviceId) {
    final normalizedId = deviceId.trim().toLowerCase();
    if (!_isCanonicalAccountId(normalizedId)) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Invalid push device UUID');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/me/push-devices/$normalizedId'),
    );
  }

  Future<Map<String, dynamic>> listNotifications({
    int limit = 30,
    String? cursor,
    String category = 'all',
    bool unreadOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/social/notifications')
          .replace(queryParameters: {
            'limit': '$limit',
            'category': category,
            'unread_only': '$unreadOnly',
            if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          }));

  /// Opens the authenticated Backend notification stream. The Backend
  /// reads the canonical notification inbox from its own PostgreSQL database;
  /// the client never calls internal services directly. Reconnect with the returned stream_cursor.
  Stream<Map<String, dynamic>> streamNotifications({String? lastEventId}) async* {
    Future<http.StreamedResponse> sendStream() async {
      final request = http.Request(
        'GET',
        baseUri.resolve('/api/social/notifications/stream'),
      );
      request.headers.addAll(await _headers());
      request.headers['Accept'] = 'text/event-stream';
      if (lastEventId != null && lastEventId.isNotEmpty) {
        request.headers['Last-Event-ID'] = lastEventId;
      }
      return _client.send(request).timeout(const Duration(seconds: 120));
    }
    var response = await sendStream();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '') ??
          (2 << retryIndex);
      if (retryAfter > 30) break;
      await response.stream.drain<void>();
      if (retryAfter > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfter));
      }
      response = await sendStream();
    }
    if (response.statusCode != 200 ||
        !(response.headers['content-type'] ?? '').toLowerCase().startsWith('text/event-stream')) {
      _decodeObject(await http.Response.fromStream(response));
      throw BackendApiException(
        'The notification stream returned an invalid response.',
        statusCode: response.statusCode,
      );
    }

    var buffer = '';
    String? eventId;
    String? eventType;
    final dataLines = <String>[];

    Map<String, dynamic>? dispatch() {
      if (dataLines.isEmpty || eventType != null && eventType != 'notification') {
        dataLines.clear();
        eventType = null;
        return null;
      }
      final decoded = jsonDecode(dataLines.join('\n'));
      dataLines.clear();
      eventType = null;
      if (decoded is! Map) {
        throw const FormatException('Notification stream event must be a JSON object.');
      }
      return <String, dynamic>{
        ...Map<String, dynamic>.from(decoded),
        if (eventId != null) 'stream_cursor': eventId,
      };
    }

    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        final newline = buffer.indexOf('\n');
        if (newline < 0) break;
        var line = buffer.substring(0, newline);
        buffer = buffer.substring(newline + 1);
        if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
        if (line.isEmpty) {
          final item = dispatch();
          if (item != null) yield item;
        } else if (line.startsWith(':')) {
          continue;
        } else if (line.startsWith('id:')) {
          eventId = line.substring(3).trimLeft();
        } else if (line.startsWith('event:')) {
          eventType = line.substring(6).trimLeft();
        } else if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trimLeft());
        }
      }
    }
    if (buffer.isNotEmpty) {
      var line = buffer;
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.startsWith('data:')) dataLines.add(line.substring(5).trimLeft());
      if (line.startsWith('id:')) eventId = line.substring(3).trimLeft();
      if (line.startsWith('event:')) eventType = line.substring(6).trimLeft();
    }
    final finalItem = dispatch();
    if (finalItem != null) yield finalItem;
  }

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request('POST', baseUri.resolve('/api/notifications/read'),
          body: {'notificationId': notificationId});

  /// Reads a member-owned Testagram profile from Main's canonical member API.
  /// Main applies block, privacy and connected-Blogger ownership rules.
  Future<Map<String, dynamic>> getProfile(String userId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members').replace(queryParameters: {'userId': userId}),
    );
    final raw = response['member'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid member profile.');
    }
    final profile = Map<String, dynamic>.from(raw);
    final privateAccount = profile['is_private'] == true || profile['is_private'] == 1;
    final following = profile['is_following'] == true || profile['is_following'] == 1;
    final pending = profile['request_pending'] == true || profile['request_pending'] == 1;
    profile
      ..['is_private'] = privateAccount
      ..['is_following'] = following
      ..['request_pending'] = pending
      ..['protected_account'] = privateAccount
      ..['can_view_posts'] = !privateAccount || following
      ..['is_self'] = false
      ..['followers_count'] = profile['followers'] ?? 0
      ..['following_count'] = profile['following'] ?? 0
      ..['follow_status'] = pending ? 'pending' : (following ? 'following' : 'none')
      ..['is_verified'] = (profile['verified_at'] ?? '').toString().isNotEmpty;

    var links = <Map<String, dynamic>>[];
    try {
      final linksResponse = await _request(
        'GET',
        baseUri.resolve('/api/profile/links').replace(queryParameters: {'userId': userId}),
      );
      final rawLinks = linksResponse['links'];
      links = rawLinks is List
          ? rawLinks.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
    } on BackendApiException {
      // A private profile may correctly hide its custom links from this viewer.
    }
    profile['profile_links'] = links;
    final savedSocialLinks = profile['social_links'] is Map
        ? Map<String, dynamic>.from(profile['social_links'] as Map)
        : <String, dynamic>{};
    profile['social_links'] = {
      ...savedSocialLinks,
      for (final link in links)
        (link['label'] ?? '').toString(): (link['url'] ?? '').toString(),
    };
    return {'data': profile};
  }

  /// Resolves the signed-in member through Main's session endpoint, then loads
  /// the same canonical profile DTO used for every other member.
  Future<Map<String, dynamic>> getMyProfile() async {
    final session = await _request('GET', baseUri.resolve('/api/me'));
    final user = session['user'];
    if (user is! Map || (user['id'] ?? '').toString().isEmpty) {
      throw const BackendApiException('Sign in to load your Testagram profile.');
    }
    final response = await getProfile(user['id'].toString());
    final canonical = Map<String, dynamic>.from(response['data'] as Map);
    final profile = canonical
      ..['is_self'] = true
      ..['can_view_posts'] = true
      ..['protected_account'] = false
      ..['display_name'] = profileNameFallback(canonical).isNotEmpty
          ? profileNameFallback(canonical)
          : (user['displayName'] ?? '')
      // Main's member DTO already prefers the member-owned Blogger avatar.
      // Never overwrite it with the Google provider fallback from /api/me.
      ..['avatar_url'] = canonical['avatar_url'] ?? user['avatarUrl'];
    return {'data': profile};
  }

  String profileNameFallback(dynamic profile) =>
      profile is Map ? (profile['display_name'] ?? '').toString() : '';

  /// Resolves a public Testagram handle through the authenticated Backend.
  /// The Backend applies discoverability, protected-account and block rules.
  Future<Map<String, dynamic>> resolveProfileUsername(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (!RegExp(r'^[A-Za-z0-9_.]{2,30}$').hasMatch(normalized)) {
      throw ArgumentError.value(username, 'username', 'Enter a valid Testagram username');
    }
    return callCapability('testagram.social.profile.resolve', input: {'username': normalized});
  }
  /// Updates the authenticated member's profile through Main's canonical
  /// profile-link route. Avatar and cover IDs must reference verified media
  /// already owned by this member in one of their connected Blogger blogs.
  Future<Map<String, dynamic>> updateMemberProfile({
    required String username,
    required String displayName,
    required String bio,
    required String website,
    required String location,
    String bloggerProfileUrl = '',
    String? avatarMediaAssetId,
    String? coverMediaAssetId,
    bool clearAvatar = false,
    bool clearCover = false,
    Map<String, String> socialLinks = const {},
    String headline = '',
    String pronouns = '',
    String profileCategory = '',
    Map<String, String> profileFields = const {},
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/profiles/link'),
        body: {
          'username': username,
          'displayName': displayName,
          'bloggerProfileUrl': bloggerProfileUrl,
          'bio': bio,
          'website': website,
          'location': location,
          'headline': headline,
          'pronouns': pronouns,
          'profileCategory': profileCategory,
          'profileFields': profileFields,
          'socialLinks': socialLinks,
          if (avatarMediaAssetId != null && avatarMediaAssetId.isNotEmpty)
            'avatarMediaAssetId': avatarMediaAssetId,
          if (coverMediaAssetId != null && coverMediaAssetId.isNotEmpty)
            'coverMediaAssetId': coverMediaAssetId,
          if (clearAvatar) 'clearAvatar': true,
          if (clearCover) 'clearCover': true,
        },
      );

  /// Lists only ready, verified images from the signed-in member's connected
  /// Blogger libraries. No local or third-party URL can be attached as profile media.
  Future<Map<String, dynamic>> getOwnedBloggerMedia({String? blogId}) =>
      _request(
        'GET',
        baseUri.resolve('/api/media').replace(queryParameters: {
          if (blogId != null && blogId.isNotEmpty) 'blogId': blogId,
        }),
      );

  Future<Map<String, dynamic>> updateProfileLinks(
    List<Map<String, String>> links,
  ) {
    if (links.length > 5) {
      throw ArgumentError.value(links.length, 'links', 'At most five profile links are allowed');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/profile/links'),
      body: {'links': links},
    );
  }

  /// Loads the privacy-filtered Blogger/native/public-video timeline from Main.
  /// Main currently uses bounded offset pagination; this adapter exposes the
  /// cursor shape expected by the Flutter profile UI without inventing a second API.
  Future<Map<String, dynamic>> getProfilePosts(
    String userId, {
    int limit = 20,
    String? cursor,
    bool mediaOnly = false,
  }) async {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/posts').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rawPosts = response['posts'];
    final rows = rawPosts is List
        ? rawPosts.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
        : <Map<String, dynamic>>[];
    final mapped = rows.map((post) {
      final html = (post['html'] ?? '').toString();
      final content = html
          .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final image = (post['image'] ?? '').toString();
      final video = (post['video'] ?? '').toString();
      return <String, dynamic>{
        ...post,
        'content': content.isNotEmpty ? content : (post['title'] ?? '').toString(),
        'image_url': image,
        'is_video': video.isNotEmpty,
        'media_urls': [
          if (image.isNotEmpty) {'url': image},
          if (video.isNotEmpty) {'url': video},
        ],
        'likes_count': post['likes_count'] ?? 0,
        'replies_count': post['replies_count'] ?? 0,
      };
    }).toList();
    final visible = mediaOnly
        ? mapped.where((post) =>
            (post['image_url'] ?? '').toString().isNotEmpty ||
            post['is_video'] == true).toList()
        : mapped;
    final hasMore = response['hasMore'] == true;
    final nextOffset = offset + rows.length;
    return {
      'data': {
        'posts': visible,
        'has_more': hasMore,
        'next_cursor': hasMore ? '$nextOffset' : '',
      },
    };
  }

  /// Loads replies or reposts authored by a member from Main's unified activity API.
  Future<Map<String, dynamic>> getProfileActivity(
    String userId, {
    required String kind,
    int limit = 20,
    int offset = 0,
  }) async {
    if (!const {'replies', 'reposts'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected replies or reposts');
    }
    if (limit < 1 || limit > 40 || offset < 0 || offset > 10000) {
      throw ArgumentError('Profile activity pagination is invalid');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/activity').replace(queryParameters: {
        'userId': userId,
        'kind': kind,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['activity'] is List
        ? (response['activity'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    return {
      'data': {
        'activity': rows,
        'has_more': response['hasMore'] == true,
        'next_offset': offset + rows.length,
      },
    };
  }

  /// Main returns up to 100 privacy-filtered connections per request.
  Future<Map<String, dynamic>> listProfileConnections(
    String userId, {
    required String kind,
    int limit = 30,
    String? cursor,
  }) async {
    if (!const {'followers', 'following'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected followers or following');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    if (offset < 0 || offset > 10000) {
      throw ArgumentError.value(cursor, 'cursor', 'Offset must be between 0 and 10000');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/$kind').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['members'] is List
        ? (response['members'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    final next = offset + rows.length;
    final hasMore = response['hasMore'] == true;
    return {
      'data': {
        'items': rows,
        'next_cursor': hasMore ? '$next' : '',
        'has_more': hasMore && next > offset,
      },
    };
  }

  Future<Map<String, dynamic>> getFollowState(String targetUserId) async {
    final response = await getProfile(targetUserId);
    final profile = response['data'] as Map;
    return {
      'following': profile['is_following'] == true || profile['is_following'] == 1,
      'pending': profile['follow_status'] == 'pending',
    };
  }

  Future<Map<String, dynamic>> followUser(String targetUserId) =>
      _request('POST', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});

  Future<Map<String, dynamic>> unfollowUser(String targetUserId) =>
      _request('DELETE', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});
  // Keep the client-side UUID rules identical to Backend socialUUIDPattern.
  // The Backend accepts RFC UUID versions 1-8 and the RFC variant bits only.
  bool _isCanonicalAccountId(String id) {
    if (id.length != 36) return false;
    final version = id.codeUnitAt(14);
    final variant = id.codeUnitAt(19);
    if (version < 49 || version > 56) return false;
    if (variant != 56 && variant != 57 && variant != 97 && variant != 98) return false;
    for (var index = 0; index < id.length; index++) {
      if (const {8, 13, 18, 23}.contains(index)) {
        if (id[index] != '-') return false;
        continue;
      }
      final code = id.codeUnitAt(index);
      final isDigit = code >= 48 && code <= 57;
      final isLowerHex = code >= 97 && code <= 102;
      if (!isDigit && !isLowerHex) return false;
      if (index == 14 && !'12345678'.contains(id[index])) return false;
      if (index == 19 && !'89ab'.contains(id[index])) return false;
    }
    return true;
  }
  /// Blocks a Testagram account. The Backend removes both directions of follow.
  Future<Map<String, dynamic>> blockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('POST', baseUri.resolve('/api/blocks'),
        body: {'userId': id});
  }

  /// Removes only the caller's block; previous follows are not restored.
  Future<Map<String, dynamic>> unblockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/blocks'),
        body: {'userId': id}, includeDeleteBody: true);
  }

  /// Reads the canonical federation preference through the public Backend API.
  /// The Testagram native access token is attached by the shared authenticated request path.
  Future<Map<String, dynamic>> getMyFederationPreference() =>
      _request('GET', baseUri.resolve('/api/me/federation'));

  /// Updates federation opt-in. Backend remains authoritative for account
  /// status, discoverability, privacy and rollout eligibility.
  Future<Map<String, dynamic>> updateMyFederationPreference({required bool enabled}) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/federation'),
        body: {'enabled': enabled},
      );

  /// Reads explicit opt-in settings for Testagram social activity emails.
  Future<Map<String, dynamic>> getMyEmailNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/email-notifications'));

  /// Saves granular consent for new-follower and new-post email notifications.
  Future<Map<String, dynamic>> updateMyEmailNotificationPreferences({
    required bool newFollowerEmailEnabled,
    required bool newPostEmailEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/email-notifications'),
        body: {
          'new_follower_email_enabled': newFollowerEmailEnabled,
          'new_post_email_enabled': newPostEmailEnabled,
        },
      );

  /// Lists remote ActivityPub and Bluesky authors followed by this native
  /// Testagram account. Remote identities remain distinct from local accounts.
  Future<Map<String, dynamic>> listRemoteAuthorSubscriptions() =>
      _request('GET', baseUri.resolve('/api/federation/subscriptions'));

  /// Subscribes to a canonical ActivityPub actor URI or Bluesky DID.
  /// The Backend/Federation services verify the identity before it is feed-eligible.
  Future<Map<String, dynamic>> subscribeRemoteAuthor({
    required String protocol,
    required String identity,
    String handle = '',
  }) {
    final normalizedProtocol = protocol.trim().toLowerCase();
    final normalizedIdentity = identity.trim();
    final normalizedHandle = handle.trim();
    if (normalizedProtocol == 'activitypub') {
      final uri = Uri.tryParse(normalizedIdentity);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
          uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
          normalizedIdentity.length > 2048) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical HTTPS ActivityPub actor URI');
      }
    } else if (normalizedProtocol == 'bluesky') {
      if (!RegExp(r'^did:(plc:[a-z2-7]{24}|web:[^\s/?#@]+)$').hasMatch(normalizedIdentity) ||
          normalizedIdentity.length > 512) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical Bluesky DID');
      }
    } else {
      throw ArgumentError.value(protocol, 'protocol', 'Protocol must be activitypub or bluesky');
    }
    if (normalizedHandle.length > 256) {
      throw ArgumentError.value(handle, 'handle', 'Remote display handle is too long');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/federation/subscriptions'),
      body: {
        'protocol': normalizedProtocol,
        'identity': normalizedIdentity,
        if (normalizedHandle.isNotEmpty) 'handle': normalizedHandle,
      },
    );
  }

  /// Removes only this user's remote-author subscription.
  Future<Map<String, dynamic>> unsubscribeRemoteAuthor(String subscriptionId) {
    final id = subscriptionId.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(id)) {
      throw ArgumentError.value(subscriptionId, 'subscriptionId', 'Invalid subscription UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/federation/subscriptions/$id'));
  }

  /// Reads the authenticated user's wallet from the native Backend ledger.
  Future<Map<String, dynamic>> getWalletBalance({String currency = 'KES'}) =>
      callCapability('testagram.wallet.balance', input: {'currency': currency});

  /// Lists the authenticated user's wallet transactions (Backend maximum: 100).
  Future<Map<String, dynamic>> listWalletTransactions({int limit = 50}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    return callCapability('testagram.wallet.transactions.list', input: {'limit': limit});
  }

  /// Resolves a recipient username before the user confirms a transfer.
  Future<Map<String, dynamic>> resolveWalletRecipient(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (normalized.length < 2 || normalized.length > 30) {
      throw ArgumentError.value(username, 'username', 'Enter a valid recipient username');
    }
    return callCapability('testagram.wallet.recipient.resolve', input: {'username': normalized});
  }

  /// Transfers funds using a client-generated idempotency key.
  Future<Map<String, dynamic>> transferWalletFunds({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty || normalizedAmount == null ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.transfer', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note,
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Looks up a previously submitted transfer by its sender-scoped idempotency key.
  /// This is read-only and is used to reconcile a lost response after app restart.
  Future<Map<String, dynamic>> getWalletTransferStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability(
      'testagram.wallet.transfer.status',
      input: {'idempotency_key': key},
    );
  }

  /// Sends a creator tip from the authenticated user's KES wallet.
  /// The Backend records it as a distinct, idempotent ledger transfer.
  Future<Map<String, dynamic>> tipWalletCreator({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty ||
        normalizedAmount == null ||
        idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.tip', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Starts a KES-only M-Pesa STK Push. Settlement is confirmed asynchronously
  /// by the signed provider callback; a successful request is not a credit.
  Future<Map<String, dynamic>> requestMpesaTopUp({
    required String phone,
    required int amountKes,
    required String idempotencyKey,
  }) {
    if (amountKes < 10 || amountKes > 150000 ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128) {
      throw ArgumentError('Amount or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.mpesa.stk_push', input: {
      'phone': phone.trim(),
      'amount_kes': amountKes,
      'currency': 'KES',
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Reads the server-side settlement state for an M-Pesa checkout request.
  Future<Map<String, dynamic>> getMpesaTopUpStatus(String checkoutRequestId) {
    if (checkoutRequestId.trim().isEmpty || checkoutRequestId.length > 128) {
      throw ArgumentError.value(checkoutRequestId, 'checkoutRequestId');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {
      'checkout_request_id': checkoutRequestId.trim(),
    });
  }

  /// Recovers an ambiguous M-Pesa attempt by its owner-scoped idempotency key.
  Future<Map<String, dynamic>> getMpesaTopUpAttemptStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {'idempotency_key': key});
  }
  /// Native Backend conversation list. Only active memberships are returned.
  Future<Map<String, dynamic>> listConversations({int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return callCapability('testagram.conversations.list', input: {'limit': limit});
  }

  /// Creates or reuses a one-to-one conversation. Group creation remains
  /// disabled until the Backend exposes explicit invitation acceptance.
  Future<Map<String, dynamic>> createConversation(List<String> memberIds, {String title = ''}) {
    if (memberIds.length != 1) {
      throw ArgumentError.value(memberIds, 'memberIds', 'Provide exactly one recipient');
    }
    return callCapability('testagram.conversations.create', input: {
      'member_ids': memberIds,
      if (title.trim().isNotEmpty) 'title': title.trim(),
    });
  }

  /// Lists encrypted message envelopes for an active conversation membership.
  Future<Map<String, dynamic>> listMessages(String conversationId, {int limit = 50, String? cursor}) {
    if (conversationId.trim().isEmpty || limit < 1 || limit > 100) {
      throw ArgumentError('Conversation ID or message limit is invalid');
    }
    return callCapability('testagram.messages.list', input: {
      'conversation_id': conversationId.trim(),
      'limit': limit,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    });
  }

  /// Writes a message only after the caller has encrypted it locally.
  /// This method accepts ciphertext and never accepts plaintext body text.
  Future<Map<String, dynamic>> sendEncryptedMessage({
    required String conversationId,
    required String ciphertext,
    required String nonce,
    required String clientMessageId,
    required int epoch,
    String aad = '',
  }) {
    if (conversationId.trim().isEmpty || ciphertext.isEmpty || nonce.isEmpty ||
        clientMessageId.trim().isEmpty || epoch < 1) {
      throw ArgumentError('Encrypted message envelope is incomplete');
    }
    return callCapability('testagram.messages.send_encrypted', input: {
      'conversation_id': conversationId.trim(),
      'ciphertext': ciphertext,
      'nonce': nonce,
      'client_message_id': clientMessageId.trim(),
      'e2ee_epoch': epoch,
      'aad': aad,
    });
  }

  Future<Map<String, dynamic>> deleteMessage(String messageId) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.delete', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> reactToMessage({
    required String messageId,
    String reaction = '❤️',
    bool remove = false,
  }) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    final emoji = reaction.trim();
    if (emoji.isEmpty || emoji.length > 32) throw ArgumentError.value(reaction, 'reaction');
    return callCapability('testagram.messages.react', input: {
      'message_id': messageId.trim(),
      'reaction': emoji,
      'remove': remove,
    });
  }
  Future<Map<String, dynamic>> markMessageRead(String messageId) {
    if (messageId.trim().isEmpty) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.mark_read', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> listConversationCalls(String conversationId) {
    if (conversationId.trim().isEmpty) throw ArgumentError.value(conversationId, 'conversationId');
    return callCapability('testagram.calls.list', input: {'conversation_id': conversationId.trim()});
  }

  Future<Map<String, dynamic>> getCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.get', input: {'call_id': callId.trim()});
  }

  /// Creates a one-to-one P2P session and returns scoped signaling and TURN credentials.
  /// A ringing session is not connected media until WebRTC reaches a connected state.
  Future<Map<String, dynamic>> createCallSession(String conversationId, {String kind = 'video'}) {
    if (conversationId.trim().isEmpty || !const {'voice', 'video'}.contains(kind)) {
      throw ArgumentError('Call session parameters are invalid');
    }
    return callCapability('testagram.calls.create', input: {
      'conversation_id': conversationId.trim(),
      'kind': kind,
    });
  }

  Future<Map<String, dynamic>> joinCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.join', input: {'call_id': callId.trim()});
  }

  /// Renews the short-lived signaling ticket for an active call participant.
  /// The Backend rechecks call membership and issues fresh TURN credentials.
  Future<Map<String, dynamic>> getCallMediaToken(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.media.token', input: {'call_id': callId.trim()});
  }

  Future<Map<String, dynamic>> endCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.end', input: {'call_id': callId.trim()});
  }

  /// Lists live Audio Spaces using the canonical Backend authorization boundary.
  Future<Map<String, dynamic>> listLiveAudioSpaces() =>
      callCapability('testagram.audio_spaces.list_live');

  Future<Map<String, dynamic>> getAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.get', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> getMyAudioSpaceStatus(String spaceId) =>
      callCapability('testagram.audio_spaces.my_status', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> createAudioSpace({
    required String title,
    String description = '',
    int maxAudience = 1000,
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000 ||
        maxAudience < 2 || maxAudience > 10000) {
      throw ArgumentError('Audio Space title, description or audience limit is invalid');
    }
    return callCapability('testagram.audio_spaces.create', input: {
      'title': name,
      'description': description.trim(),
      'max_audience': maxAudience,
    });
  }

  Future<Map<String, dynamic>> joinAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.join', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> leaveAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.leave', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> requestAudioSpaceSpeaker(String spaceId) =>
      callCapability('testagram.audio_spaces.request_speaker', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> listAudioSpaceSpeakerRequests(String spaceId) =>
      callCapability('testagram.audio_spaces.pending_speaker_requests', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> decideAudioSpaceSpeaker({
    required String spaceId,
    required String userId,
    required bool approve,
  }) {
    if (userId.trim().isEmpty || userId.length > 64) {
      throw ArgumentError.value(userId, 'userId');
    }
    return callCapability('testagram.audio_spaces.decide_speaker', input: {
      'space_id': _requiredSpaceId(spaceId),
      'user_id': userId.trim(),
      'decision': approve ? 'approved' : 'denied',
    });
  }

  Future<Map<String, dynamic>> updateAudioSpace({
    required String spaceId,
    required String title,
    String description = '',
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000) {
      throw ArgumentError('Audio Space update is invalid');
    }
    return callCapability('testagram.audio_spaces.update', input: {
      'space_id': _requiredSpaceId(spaceId),
      'title': name,
      'description': description.trim(),
    });
  }

  Future<Map<String, dynamic>> endAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.end', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> sendAudioSpaceSuperchat({
    required String spaceId,
    required String message,
    required String amount,
    required String idempotencyKey,
  }) {
    if (message.trim().isEmpty || utf8.encode(message.trim()).length > 280 ||
        amount.trim().isEmpty || idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128) {
      throw ArgumentError('Audio Space Super Chat details are invalid');
    }
    return callCapability('testagram.audio_spaces.superchat', input: {
      'space_id': _requiredSpaceId(spaceId),
      'message': message.trim(),
      'amount': amount.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  String _requiredSpaceId(String value) {
    final id = value.trim();
    if (id.isEmpty || id.length > 64) throw ArgumentError.value(value, 'spaceId');
    return id;
  }

  /// Follow-request moderation uses Main's canonical follow-request handlers.
  Future<Map<String, dynamic>> listFollowRequests() async {
    final response = await _request('GET', baseUri.resolve('/api/follow-requests'));
    final rows = response['requests'] is List
        ? (response['requests'] as List).whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'user_id': row['requester_id'] ?? row['user_id']};
          }).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': rows}};
  }

  Future<Map<String, dynamic>> acceptFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'accept'});
  }

  Future<Map<String, dynamic>> rejectFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'reject'});
  }

  Future<Map<String, dynamic>> getPostPoll(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/poll'));
  }

  Future<Map<String, dynamic>> getPostReactionState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reaction'));
  }

  Future<Map<String, dynamic>> getPostRepostState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reposts'));
  }

  Future<Map<String, dynamic>> getPublicFeed({int limit = 20, String? before}) {
    if (limit < 1 || limit > 50) throw ArgumentError.value(limit, 'limit');
    final query = <String, String>{'limit': '$limit'};
    if (before != null && before.trim().isNotEmpty) query['before'] = before.trim();
    return _request('GET', baseUri.resolve('/api/feed/public').replace(queryParameters: query));
  }

  String _requiredThreadId(String value) {
    final id = value.trim();
    if (!_isCanonicalAccountId(id.toLowerCase())) {
      throw ArgumentError.value(value, 'threadId', 'Invalid Testagram thread UUID');
    }
    return id.toLowerCase();
  }

  Future<Map<String, dynamic>> getThread(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> deleteThread(String threadId) =>
      _request('DELETE', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> listThreadLikes(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadLikeState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes/state'));

  Future<Map<String, dynamic>> listThreadReposts(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadRepostState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts/state'));

  Future<Map<String, dynamic>> getThreadLikeStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/likes/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadRepostStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/reposts/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadBookmarkStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/bookmarks/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getBrowsingHistory() =>
      _request('GET', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> recordBrowsingHistory({
    required String entityType,
    required String entityId,
    Map<String, dynamic> metadata = const {},
  }) {
    if (!const {'post', 'thread', 'video'}.contains(entityType.trim().toLowerCase()) ||
        entityId.trim().isEmpty || entityId.length > 64) {
      throw ArgumentError('Browsing history item is invalid');
    }
    return _request('POST', baseUri.resolve('/api/social/history'), body: {
      'entity_type': entityType.trim().toLowerCase(),
      'entity_id': entityId.trim(),
      'metadata': metadata,
    });
  }

  Future<Map<String, dynamic>> clearBrowsingHistory() =>
      _request('DELETE', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> listOwnedMedia() =>
      _request('POST', baseUri.resolve('/api/media/list'), body: const {});

  Future<Map<String, dynamic>> getPrivateMediaDownloadUrl(String key) {
    if (key.trim().isEmpty || key.length > 1024) throw ArgumentError.value(key, 'key');
    return _request('POST', baseUri.resolve('/api/media/private-download-url'),
        body: {'key': key.trim()});
  }

  /// Calls a first-party Backend capability. Product data never bypasses
  /// the Backend and the Testagram native access token is attached by the shared request path.
  Future<List<Map<String, dynamic>>> getCreatorVideoChannels() async {
    final result = await _request('GET', baseUri.resolve('/api/video/channels'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator channel list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> getPublicVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/video/channels/$id'),
      authenticated: false,
    );
  }

  Future<Map<String, dynamic>> subscribeToCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<Map<String, dynamic>> unsubscribeFromCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<List<Map<String, dynamic>>> getCreatorVideos() async {
    final result = await _request('GET', baseUri.resolve('/api/video/uploads'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator video list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> createCreatorVideoChannel({
    required String handle,
    required String name,
    String description = '',
  }) {
    final normalizedHandle = handle.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final normalizedName = name.trim();
    final validHandle = normalizedHandle.length >= 3 && normalizedHandle.length <= 40 &&
        normalizedHandle.split('').every((character) => RegExp(r'[a-z0-9._-]').hasMatch(character));
    if (!validHandle || normalizedName.isEmpty || normalizedName.length > 120 || description.length > 2000) {
      throw ArgumentError('Enter a valid channel handle, name and description.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels'),
      body: {
        'handle': normalizedHandle,
        'name': normalizedName,
        'description': description.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> uploadCreatorVideo({
    required String filePath,
    required String channelId,
    required String title,
    String description = '',
  }) async {
    final normalizedTitle = title.trim();
    final filename = filePath.split('/').last;
    final extension = filename.contains('.') ? filename.substring(filename.lastIndexOf('.')).toLowerCase() : '';
    if (filePath.trim().isEmpty || channelId.trim().isEmpty || normalizedTitle.isEmpty ||
        normalizedTitle.length > 200 || description.length > 4000 ||
        !const {'.mp4', '.mov', '.mkv', '.webm'}.contains(extension)) {
      throw ArgumentError('Choose a valid MP4, MOV, MKV or WebM video and enter its title.');
    }
    Future<http.Response> send({bool forceRefresh = false}) async {
      final request = http.MultipartRequest('POST', baseUri.resolve('/api/video/uploads'))
        ..headers.addAll(await _headers(forceRefresh: forceRefresh))
        ..fields['channel_id'] = channelId
        ..fields['title'] = normalizedTitle
        ..fields['description'] = description.trim()
        ..fields['visibility'] = 'private'
        ..files.add(await http.MultipartFile.fromPath('video', filePath));
      final streamed = await _client.send(request).timeout(const Duration(hours: 2));
      return http.Response.fromStream(streamed);
    }
    http.Response response;
    try {
      response = await send();
      if (response.statusCode == 401) response = await send(forceRefresh: true);
    } on TimeoutException {
      throw const BackendApiException('Upload status is unknown after the connection timed out. Do not retry the same file until the upload has been checked.');
    } on http.ClientException {
      throw const BackendApiException('The upload connection was interrupted. Its final status is unknown; do not retry the same file until it has been checked.');
    }
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> getCreatorVideoStatus(String videoId) {
    return _request('GET', baseUri.resolve('/api/video/uploads/$videoId'));
  }

  Future<Map<String, dynamic>> publishCreatorVideo(String videoId) {
    return _request('POST', baseUri.resolve('/api/video/uploads/$videoId/publish'));
  }

  Future<void> deleteCreatorVideo(String videoId) async {
    final id = videoId.trim();
    final parts = id.split('-');
    final validId = parts.length == 5 &&
        parts[0].length == 8 &&
        parts[1].length == 4 &&
        parts[2].length == 4 &&
        parts[3].length == 4 &&
        parts[4].length == 12 &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(parts.join());
    if (!validId) {
      throw ArgumentError.value(videoId, 'videoId', 'A valid video ID is required.');
    }
    await _request('DELETE', baseUri.resolve('/api/video/uploads/$id'));
  }

  Future<List<String>> getCreatorVideoChannelSubscriptions() async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/video/subscriptions'),
    );
    final items = response['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => (item['channel_id'] ?? '').toString())
        .where((id) => _isCanonicalAccountId(id))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> getVideoFeed() async {
    // The TV feed is public. Do not make anonymous viewing depend on a
    // native account token; the Backend enforces visibility on the feed.
    final response = await _retrySafeReadDuringWake(() => _client.get(
      baseUri.resolve('/api/video/feed'),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 120)));
    return _decodeList(response);
  }

  Uri videoManifestUri(String videoId) =>
      baseUri.resolve('/api/video/uploads/$videoId/manifest');

  // Manifest and HLS segment access is authorized by the short-lived,
  // video-scoped playback token in the Backend redirect, not account identity.
  Future<Map<String, String>> videoPlaybackHeaders() async => const {};

  Future<void> recordVideoView(String videoId, String session) async {
    if (session.length < 8 ||
        session.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(session)) {
      throw ArgumentError.value(session, 'session', 'Invalid playback session identifier');
    }
    final response = await _client.post(
      baseUri.resolve('/api/video/uploads/$videoId/view'),
      headers: {
        'Accept': 'application/json',
        'X-Playback-Session': session,
      },
    ).timeout(const Duration(seconds: 120));
    _decodeObject(response);
  }
  Future<bool> likeVideo(String videoId) async {
    final result = await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/like'));
    return result['liked'] == true;
  }

  Future<List<Map<String, dynamic>>> getVideoComments(String videoId) =>
      _requestList(baseUri.resolve('/api/video/uploads/$videoId/comments'));

  Future<void> addVideoComment(String videoId, String body) async {
    final value = body.trim();
    if (value.isEmpty || value.length > 4000) {
      throw const BackendApiException('Comments must contain 1–4000 characters.');
    }
    await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/comments'),
        body: {'body': value});
  }

  Future<List<Map<String, dynamic>>> _requestList(Uri uri) async {
    Future<http.Response> send({bool forceRefresh = false}) async =>
        _client.get(uri, headers: await _headers(forceRefresh: forceRefresh))
            .timeout(const Duration(seconds: 120));
    var forceRefresh = false;
    var response = await send();
    if (response.statusCode == 401) {
      forceRefresh = true;
      response = await send(forceRefresh: true);
    }
    response = await _retrySafeReadDuringWake(
      () => send(forceRefresh: forceRefresh),
      initialResponse: response,
    );
    return _decodeList(response);
  }

  // All read-only API surfaces share the same bounded recovery behavior.
  // The edge has already attempted the provider wake; these retries allow a
  // slow application/database cold start to finish without replaying writes.
  Future<http.Response> _retrySafeReadDuringWake(
    Future<http.Response> Function() send, {
    http.Response? initialResponse,
  }) async {
    var response = initialResponse ?? await send();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfterSeconds =
          _retryAfterSeconds(response) ?? (2 << retryIndex);
      if (retryAfterSeconds > 30) break;
      if (retryAfterSeconds > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
      }
      response = await send();
    }
    return response;
  }

  List<Map<String, dynamic>> _decodeList(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid list response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['message'] ?? decoded['error'] ?? 'Video request failed').toString()
          : ['Video request failed (', response.statusCode, ').'].join();
      throw BackendApiException(message, statusCode: response.statusCode);
    }
    if (decoded is! List) {
      throw const BackendApiException('The server returned an invalid list response.');
    }
    return decoded.whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<Map<String, dynamic>> callCapability(
    String capability, {
    Map<String, dynamic> input = const {},
  }) {
    if (capability.trim().isEmpty || capability.length > 128) {
      throw ArgumentError.value(capability, 'capability', 'Invalid capability name');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/capability'),
      body: {'capability': capability, 'input': input},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    Map<String, String> extraHeaders = const {},
    bool authenticated = true,
    bool includeDeleteBody = false,
    void Function(int statusCode)? onResponseStatus,
  }) async {
    Future<http.Response> send(
      Map<String, String> headers, {
      Duration timeout = const Duration(seconds: 120),
    }) async {
      try {
        // InstaBox can hold the first public-port request while an idle-paused
        // machine resumes and the app listener becomes ready. Its documented
        // cold-start window can exceed the old 20-second client timeout.
        switch (method) {
          case 'GET':
            return await _client.get(uri, headers: headers).timeout(timeout);
          case 'POST':
            return await _client.post(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'PUT':
            return await _client.put(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'DELETE':
            return await _client.delete(uri, headers: headers,
              body: includeDeleteBody ? jsonEncode(body ?? {}) : null).timeout(timeout);
          default:
            throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');
        }
      } on TimeoutException {
        throw const BackendApiException(
          'The request timed out. Check your connection and try again.',
        );
      } on http.ClientException {
        throw const BackendApiException(
          'Could not connect to Testagram. Check your connection.',
        );
      }
    }

    Map<String, String> headers = {
      if (authenticated) ...await _headers() else 'Accept': 'application/json',
      ...extraHeaders,
      if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
    };
    var response = await send(headers);

    // Native access tokens are short-lived. Retry exactly once after the
    // shared session manager rotates the refresh token. Backend auth rejects
    // before executing protected handlers, so this retry cannot duplicate a
    // successfully applied product mutation.
    if (authenticated && response.statusCode == 401) {
      headers = {
        ...await _headers(forceRefresh: true),
        ...extraHeaders,
        if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
      };
      response = await send(headers);
    }

    // An idle InstaBox machine is woken by the real request through the
    // Cloudflare gateway. The gateway marks recovery responses explicitly and
    // supplies Retry-After. Retry once only for safe reads or requests carrying
    // an endpoint-supported Idempotency-Key; never duplicate an arbitrary POST.
    final hasIdempotencyKey = headers.entries.any((entry) =>
        entry.key.toLowerCase() == 'idempotency-key' && entry.value.trim().isNotEmpty);
    // Keep mutation replay narrowly scoped. A generic Idempotency-Key never
    // makes an arbitrary write safe to replay at the client or edge.
    final idempotentPostCreate = method == 'POST' &&
        uri.path == '/api/social/posts' &&
        hasIdempotencyKey;
    // These POST capabilities are read-only lookups. The capability endpoint
    // uses POST for transport, but these exact names perform no product writes;
    // replaying the identical body after the edge confirms readiness is safe.
    final safeReadCapability = method == 'POST' &&
        uri.path == '/api/capability' &&
        const {
          'testagram.wallet.transactions.list',
          'testagram.wallet.transfer.status',
          'testagram.wallet.mpesa.status',
          'testagram.wallet.recipient.resolve',
        }.contains(body?['capability']);
    final replaySafe =
        const {'GET', 'HEAD', 'OPTIONS'}.contains(method) ||
        idempotentPostCreate ||
        safeReadCapability;
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'attempted' &&
        replaySafe) {
      // A genuine request is the InstaBox native wake-on-use trigger. Allow a
      // short, bounded cold-start window for safe reads and the one endpoint
      // whose POST contract guarantees idempotent replay. Never loop forever
      // or wait through a provider max-run cooldown.
      for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
        final retryAfterSeconds =
            _retryAfterSeconds(response) ?? (2 << retryIndex);
        if (retryAfterSeconds > 30) break;
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
        if (response.statusCode != 503 ||
            response.headers['x-testagram-recovery'] != 'attempted') {
          break;
        }
      }
    }
    // The edge deliberately does not replay POST capabilities. Once it marks
    // the machine/application ready, retry only the exact read-only capability
    // allowlist above. Never replay STK Push, transfers, or arbitrary writes.
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready' &&
        safeReadCapability) {
      final retryAfterSeconds = _retryAfterSeconds(response) ?? 1;
      if (retryAfterSeconds <= 30) {
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
      }
    }
    onResponseStatus?.call(response.statusCode);
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready') {
      throw const BackendApiException(
        'Testagram is awake and ready. Check whether the action completed before submitting it again.',
        statusCode: 503,
        code: 'API_ORIGIN_RETRY_READY',
        retryAfter: Duration(seconds: 1),
      );
    }
    return _decodeObject(response);
  }

  Future<Map<String, String>> _headers({bool forceRefresh = false}) async {
    final token = await getAccessToken(forceRefresh: forceRefresh);
    if (token == null || token.trim().isEmpty) {
      throw const BackendApiException('Your session has expired. Sign in again.', statusCode: 401);
    }
    return {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  int? _retryAfterSeconds(http.Response response) {
    final value = int.tryParse(response.headers['retry-after']?.trim() ?? '');
    return value != null && value >= 0 ? value : null;
  }

  Map<String, dynamic> _decodeObject(http.Response response) {
    // HTTP 204 is a successful response with no representation. Treat it as
    // an empty object so DELETE endpoints do not fail JSON decoding.
    if (response.statusCode == 204 ||
        (response.statusCode >= 200 && response.statusCode < 300 && response.body.trim().isEmpty)) {
      return <String, dynamic>{};
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = decoded is Map
          ? (decoded['message'] ?? (error is Map ? error['message'] : error))?.toString()
          : null;
      final retryAfterSeconds = _retryAfterSeconds(response);
      final isMachineRecovery = response.statusCode == 503 &&
          response.headers['x-testagram-recovery'] == 'attempted';
      final errorCode = error is Map
          ? error['code']?.toString()
          : isMachineRecovery && error is String
              ? error
              : null;
      final readableMessage = isMachineRecovery
          ? (retryAfterSeconds != null && retryAfterSeconds > 30
              ? 'Testagram is temporarily unavailable. Please try again in $retryAfterSeconds seconds.'
              : 'Testagram is waking up. Please try again shortly.')
          : (message?.isNotEmpty == true ? message! : 'Request failed. Please try again.');
      throw BackendApiException(
        readableMessage,
        statusCode: response.statusCode,
        code: errorCode,
        retryAfter: retryAfterSeconds == null ? null : Duration(seconds: retryAfterSeconds),
      );
    }
    if (decoded is Map<String, dynamic>) return decoded;
    throw const BackendApiException('The server returned an unexpected response.');
  }

  void close() => _client.close();
}

class BackendApiException implements Exception {
  const BackendApiException(this.message, {this.statusCode, this.code, this.retryAfter});
  final String message;
  final int? statusCode;
  /// Stable machine-readable Backend error code, when supplied by the API.
  final String? code;
  /// Server-provided wait before retrying a temporarily unavailable service.
  final Duration? retryAfter;

  @override
  String toString() => message;
}).hasMatch(idempotencyKey)) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey', 'Invalid idempotency key');
    }
    final title = normalizedTitle.startsWith('Quote: ')
        ? normalizedTitle
        : 'Quote: $normalizedTitle';
    return _request(
      'POST',
      baseUri.resolve('/api/posts'),
      body: {
        'blogId': normalizedBlogId,
        'title': title.length > 300 ? title.substring(0, 300) : title,
        'content': normalizedContent,
        'labels': const <String>[],
        'draft': false,
        'quoteOf': normalizedPostKey,
        'quoteOfTitle': normalizedTitle,
        'quoteOfAuthor': normalizedAuthor,
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
  }

  Future<Map<String, dynamic>> getPrepublicationReviewStatus(String reviewId) {
    final id = reviewId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(reviewId, 'reviewId', 'Invalid pre-publication review UUID');
    }
    return _request('GET', baseUri.resolve('/api/social/moderation/reviews/${Uri.encodeComponent(id)}'));
  }

  /// Resolves a canonical Blogger, native Testagram or public-video metadata post
  /// through Main's privacy-filtered detail endpoint.
  Future<Map<String, dynamic>> getPost(String postId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/posts').replace(queryParameters: {'postKey': postId}),
    );
    final raw = response['post'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid post detail response.');
    }
    final post = Map<String, dynamic>.from(raw);
    final html = (post['content'] ?? '').toString();
    final content = html
        .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ').trim();
    return {
      'data': {
        ...post,
        'content': content,
        'image_url': (post['image_url'] ?? '').toString(),
        'profiles': post['profiles'] is Map
            ? Map<String, dynamic>.from(post['profiles'] as Map)
            : <String, dynamic>{},
      },
    };
  }

  /// Main records views against canonical post keys with daily viewer de-duplication.
  Future<Map<String, dynamic>> recordPostView(String postId) =>
      _request('POST', baseUri.resolve('/api/post-views'),
          body: {'postKeys': [postId]});

  Future<Map<String, dynamic>> getPostInteractionSummary(String postId) async {
    final payload = await getFeedEngagement([postId]);
    final rawData = payload['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : payload;
    final rawReactions = data['reactions'];
    final rawReposts = data['reposts'];
    final reaction = rawReactions is Map && rawReactions[postId] is Map
        ? Map<String, dynamic>.from(rawReactions[postId] as Map)
        : <String, dynamic>{};
    final repost = rawReposts is Map && rawReposts[postId] is Map
        ? Map<String, dynamic>.from(rawReposts[postId] as Map)
        : <String, dynamic>{};
    var bookmarked = false;
    try {
      final saved = await _request('GET', baseUri.resolve('/api/bookmarks'));
      final rows = saved['bookmarks'];
      bookmarked = rows is List && rows.any((row) =>
          row is Map && row['post_key']?.toString() == postId);
    } on BackendApiException catch (error) {
      if (error.statusCode != 401 && error.statusCode != 403) rethrow;
    }
    return {
      'data': {
        'likes': reaction['count'] ?? 0,
        'is_liked': reaction['liked'] == true,
        'reposts': repost['count'] ?? 0,
        'is_reposted': repost['reposted'] == true,
        'is_bookmarked': bookmarked,
      },
    };
  }

  Future<Map<String, dynamic>> reactToPost(String postId, {String emoji = '❤️'}) =>
      _socialApi.setPostLiked(postId, liked: true);

  Future<Map<String, dynamic>> removePostReaction(String postId) =>
      _socialApi.setPostLiked(postId, liked: false);

  Future<Map<String, dynamic>> repostPost(String postId, {String quote = ''}) =>
      _socialApi.setPostReposted(postId, reposted: true);

  Future<Map<String, dynamic>> removePostRepost(String postId) =>
      _socialApi.setPostReposted(postId, reposted: false);

  Future<Map<String, dynamic>> bookmarkPost(String postId) =>
      _request('POST', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> removePostBookmark(String postId) =>
      _request('DELETE', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> listPostReplies(String postId, {int limit = 50}) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _socialApi.getPostComments(postId);
    final raw = response['comments'];
    final items = raw is List
        ? raw.whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'content': row['body'] ?? row['content'] ?? ''};
          }).take(limit).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': items}};
  }

  Future<Map<String, dynamic>> listPostInteractions(
    String postId, {
    required String kind,
    int limit = 100,
  }) async {
    if (!const {'likes', 'reposts', 'quotes'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Unsupported post interaction kind');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/post-interactions').replace(queryParameters: {
        'postKey': postId,
        'kind': kind,
        'limit': '$limit',
      }),
    );
    return {'data': response};
  }

  Future<Map<String, dynamic>> createPostReply(String postId, String content) =>
      _socialApi.createPostComment(postId, content);

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _socialApi.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      );

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _socialApi.resolvePublicBloggerVideo(postKey);

  /// Reads Testagram engagement for canonical Blogger post URLs as well as native posts.
  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) =>
      _socialApi.getFeedEngagement(postKeys);

  /// Sets a like against the canonical post key used by the unified social feed.
  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _socialApi.setPostLiked(postKey, liked: liked);

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _socialApi.setPostReposted(postKey, reposted: reposted);

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _socialApi.getPostComments(postKey);

  @override
  Future<Map<String, dynamic>> createPostComment(String postKey, String body) =>
      _socialApi.createPostComment(postKey, body);

  /// Returns public hashtag topics ordered by distinct-post volume over seven days.
  Future<Map<String, dynamic>> getTrendingHashtags({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/trending').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Returns globally trending public discussion words from the last seven days.
  Future<Map<String, dynamic>> getTrendingWords({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/trends/words').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Loads a privacy-filtered, cursor-paginated hashtag timeline.
  Future<Map<String, dynamic>> getHashtagTimeline(
    String tag, {
    int limit = 20,
    String? cursor,
  }) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}').replace(
        queryParameters: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'before': cursor,
        },
      ),
    );
  }

  /// Follows a hashtag as a private viewer-interest signal for Explore.
  Future<Map<String, dynamic>> followHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'POST',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
      body: const {},
    );
  }

  /// Removes the current viewer's hashtag-interest signal.
  Future<Map<String, dynamic>> unfollowHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'DELETE',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
    );
  }

  String _normalizeHashtag(String tag) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    return normalized;
  }

  Future<Map<String, dynamic>> search({
    required String query,
    String kind = 'all',
    int limit = 20,
    String? from,
    String? since,
    String? until,
    String? language,
    String sort = 'latest',
    bool mediaOnly = false,
    bool videoOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/search').replace(queryParameters: {
        'q': query,
        'kind': kind,
        'limit': '$limit',
        'sort': sort,
        if (from != null && from.trim().isNotEmpty)
          'from': from.trim().replaceFirst(RegExp(r'^@'), ''),
        if (since != null && since.trim().isNotEmpty) 'since': since.trim(),
        if (until != null && until.trim().isNotEmpty) 'until': until.trim(),
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim().toLowerCase(),
        if (mediaOnly) 'media_only': 'true',
        if (videoOnly) 'video_only': 'true',
      }));

  Future<Map<String, dynamic>> listPolls({int limit = 20, int offset = 0}) =>
      _request('GET', baseUri.resolve('/api/social/polls').replace(queryParameters: {
        'limit': '$limit',
        'offset': '$offset',
      }));

  Future<Map<String, dynamic>> getPoll(String pollId) =>
      _request('GET', baseUri.resolve('/api/social/polls/$pollId'));

  Future<Map<String, dynamic>> createPoll({
    required String question,
    String description = '',
    required List<String> options,
    DateTime? endsAt,
    String mediaObjectKey = '',
  }) =>
      _request('POST', baseUri.resolve('/api/social/polls'), body: {
        'question': question,
        'description': description,
        'options': options,
        if (endsAt != null) 'ends_at': endsAt.toUtc().toIso8601String(),
        if (mediaObjectKey.isNotEmpty) 'media_object_key': mediaObjectKey,
      });

  Future<Map<String, dynamic>> votePoll(String pollId, String optionId) =>
      _request('POST', baseUri.resolve('/api/social/polls/$pollId/vote'),
          body: {'option_id': optionId});

  Future<Map<String, dynamic>> getMyNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/notification-preferences'));

  Future<Map<String, dynamic>> updateMyNotificationPreferences({
    bool? pushSocialEnabled,
    bool? pushWalletEnabled,
    bool? pushMessagesEnabled,
    bool? pushCommerceEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/notification-preferences'),
        body: {
          if (pushSocialEnabled != null) 'push_social_enabled': pushSocialEnabled,
          if (pushWalletEnabled != null) 'push_wallet_enabled': pushWalletEnabled,
          if (pushMessagesEnabled != null) 'push_messages_enabled': pushMessagesEnabled,
          if (pushCommerceEnabled != null) 'push_commerce_enabled': pushCommerceEnabled,
        },
      );

  /// Registers or refreshes this authenticated account's provider token.
  /// The Backend encrypts the token and never returns it in API responses.
  Future<Map<String, dynamic>> registerPushDevice({
    required String platform,
    required String provider,
    required String token,
  }) {
    final normalizedPlatform = platform.trim().toLowerCase();
    final normalizedProvider = provider.trim().toLowerCase();
    final normalizedToken = token;
    if (!const {'android', 'ios'}.contains(normalizedPlatform) ||
        (normalizedPlatform == 'android' && normalizedProvider != 'fcm') ||
        (normalizedPlatform == 'ios' &&
            !const {'fcm', 'apns'}.contains(normalizedProvider)) ||
        normalizedToken.length < 32 ||
        normalizedToken.length > 4096 ||
        normalizedToken != normalizedToken.trim() ||
        RegExp(r'\s').hasMatch(normalizedToken)) {
      throw ArgumentError('Invalid push device registration.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/me/push-devices'),
      body: {
        'platform': normalizedPlatform,
        'provider': normalizedProvider,
        'token': normalizedToken,
      },
    );
  }

  Future<Map<String, dynamic>> listPushDevices() =>
      _request('GET', baseUri.resolve('/api/me/push-devices'));

  Future<Map<String, dynamic>> revokePushDevice(String deviceId) {
    final normalizedId = deviceId.trim().toLowerCase();
    if (!_isCanonicalAccountId(normalizedId)) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Invalid push device UUID');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/me/push-devices/$normalizedId'),
    );
  }

  Future<Map<String, dynamic>> listNotifications({
    int limit = 30,
    String? cursor,
    String category = 'all',
    bool unreadOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/social/notifications')
          .replace(queryParameters: {
            'limit': '$limit',
            'category': category,
            'unread_only': '$unreadOnly',
            if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          }));

  /// Opens the authenticated Backend notification stream. The Backend
  /// reads the canonical notification inbox from its own PostgreSQL database;
  /// the client never calls internal services directly. Reconnect with the returned stream_cursor.
  Stream<Map<String, dynamic>> streamNotifications({String? lastEventId}) async* {
    Future<http.StreamedResponse> sendStream() async {
      final request = http.Request(
        'GET',
        baseUri.resolve('/api/social/notifications/stream'),
      );
      request.headers.addAll(await _headers());
      request.headers['Accept'] = 'text/event-stream';
      if (lastEventId != null && lastEventId.isNotEmpty) {
        request.headers['Last-Event-ID'] = lastEventId;
      }
      return _client.send(request).timeout(const Duration(seconds: 120));
    }
    var response = await sendStream();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '') ??
          (2 << retryIndex);
      if (retryAfter > 30) break;
      await response.stream.drain<void>();
      if (retryAfter > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfter));
      }
      response = await sendStream();
    }
    if (response.statusCode != 200 ||
        !(response.headers['content-type'] ?? '').toLowerCase().startsWith('text/event-stream')) {
      _decodeObject(await http.Response.fromStream(response));
      throw BackendApiException(
        'The notification stream returned an invalid response.',
        statusCode: response.statusCode,
      );
    }

    var buffer = '';
    String? eventId;
    String? eventType;
    final dataLines = <String>[];

    Map<String, dynamic>? dispatch() {
      if (dataLines.isEmpty || eventType != null && eventType != 'notification') {
        dataLines.clear();
        eventType = null;
        return null;
      }
      final decoded = jsonDecode(dataLines.join('\n'));
      dataLines.clear();
      eventType = null;
      if (decoded is! Map) {
        throw const FormatException('Notification stream event must be a JSON object.');
      }
      return <String, dynamic>{
        ...Map<String, dynamic>.from(decoded),
        if (eventId != null) 'stream_cursor': eventId,
      };
    }

    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        final newline = buffer.indexOf('\n');
        if (newline < 0) break;
        var line = buffer.substring(0, newline);
        buffer = buffer.substring(newline + 1);
        if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
        if (line.isEmpty) {
          final item = dispatch();
          if (item != null) yield item;
        } else if (line.startsWith(':')) {
          continue;
        } else if (line.startsWith('id:')) {
          eventId = line.substring(3).trimLeft();
        } else if (line.startsWith('event:')) {
          eventType = line.substring(6).trimLeft();
        } else if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trimLeft());
        }
      }
    }
    if (buffer.isNotEmpty) {
      var line = buffer;
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.startsWith('data:')) dataLines.add(line.substring(5).trimLeft());
      if (line.startsWith('id:')) eventId = line.substring(3).trimLeft();
      if (line.startsWith('event:')) eventType = line.substring(6).trimLeft();
    }
    final finalItem = dispatch();
    if (finalItem != null) yield finalItem;
  }

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request('POST', baseUri.resolve('/api/notifications/read'),
          body: {'notificationId': notificationId});

  /// Reads a member-owned Testagram profile from Main's canonical member API.
  /// Main applies block, privacy and connected-Blogger ownership rules.
  Future<Map<String, dynamic>> getProfile(String userId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members').replace(queryParameters: {'userId': userId}),
    );
    final raw = response['member'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid member profile.');
    }
    final profile = Map<String, dynamic>.from(raw);
    final privateAccount = profile['is_private'] == true || profile['is_private'] == 1;
    final following = profile['is_following'] == true || profile['is_following'] == 1;
    final pending = profile['request_pending'] == true || profile['request_pending'] == 1;
    profile
      ..['is_private'] = privateAccount
      ..['is_following'] = following
      ..['request_pending'] = pending
      ..['protected_account'] = privateAccount
      ..['can_view_posts'] = !privateAccount || following
      ..['is_self'] = false
      ..['followers_count'] = profile['followers'] ?? 0
      ..['following_count'] = profile['following'] ?? 0
      ..['follow_status'] = pending ? 'pending' : (following ? 'following' : 'none')
      ..['is_verified'] = (profile['verified_at'] ?? '').toString().isNotEmpty;

    var links = <Map<String, dynamic>>[];
    try {
      final linksResponse = await _request(
        'GET',
        baseUri.resolve('/api/profile/links').replace(queryParameters: {'userId': userId}),
      );
      final rawLinks = linksResponse['links'];
      links = rawLinks is List
          ? rawLinks.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
    } on BackendApiException {
      // A private profile may correctly hide its custom links from this viewer.
    }
    profile['profile_links'] = links;
    final savedSocialLinks = profile['social_links'] is Map
        ? Map<String, dynamic>.from(profile['social_links'] as Map)
        : <String, dynamic>{};
    profile['social_links'] = {
      ...savedSocialLinks,
      for (final link in links)
        (link['label'] ?? '').toString(): (link['url'] ?? '').toString(),
    };
    return {'data': profile};
  }

  /// Resolves the signed-in member through Main's session endpoint, then loads
  /// the same canonical profile DTO used for every other member.
  Future<Map<String, dynamic>> getMyProfile() async {
    final session = await _request('GET', baseUri.resolve('/api/me'));
    final user = session['user'];
    if (user is! Map || (user['id'] ?? '').toString().isEmpty) {
      throw const BackendApiException('Sign in to load your Testagram profile.');
    }
    final response = await getProfile(user['id'].toString());
    final canonical = Map<String, dynamic>.from(response['data'] as Map);
    final profile = canonical
      ..['is_self'] = true
      ..['can_view_posts'] = true
      ..['protected_account'] = false
      ..['display_name'] = profileNameFallback(canonical).isNotEmpty
          ? profileNameFallback(canonical)
          : (user['displayName'] ?? '')
      // Main's member DTO already prefers the member-owned Blogger avatar.
      // Never overwrite it with the Google provider fallback from /api/me.
      ..['avatar_url'] = canonical['avatar_url'] ?? user['avatarUrl'];
    return {'data': profile};
  }

  String profileNameFallback(dynamic profile) =>
      profile is Map ? (profile['display_name'] ?? '').toString() : '';

  /// Resolves a public Testagram handle through the authenticated Backend.
  /// The Backend applies discoverability, protected-account and block rules.
  Future<Map<String, dynamic>> resolveProfileUsername(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (!RegExp(r'^[A-Za-z0-9_.]{2,30}$').hasMatch(normalized)) {
      throw ArgumentError.value(username, 'username', 'Enter a valid Testagram username');
    }
    return callCapability('testagram.social.profile.resolve', input: {'username': normalized});
  }
  /// Updates the authenticated member's profile through Main's canonical
  /// profile-link route. Avatar and cover IDs must reference verified media
  /// already owned by this member in one of their connected Blogger blogs.
  Future<Map<String, dynamic>> updateMemberProfile({
    required String username,
    required String displayName,
    required String bio,
    required String website,
    required String location,
    String bloggerProfileUrl = '',
    String? avatarMediaAssetId,
    String? coverMediaAssetId,
    bool clearAvatar = false,
    bool clearCover = false,
    Map<String, String> socialLinks = const {},
    String headline = '',
    String pronouns = '',
    String profileCategory = '',
    Map<String, String> profileFields = const {},
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/profiles/link'),
        body: {
          'username': username,
          'displayName': displayName,
          'bloggerProfileUrl': bloggerProfileUrl,
          'bio': bio,
          'website': website,
          'location': location,
          'headline': headline,
          'pronouns': pronouns,
          'profileCategory': profileCategory,
          'profileFields': profileFields,
          'socialLinks': socialLinks,
          if (avatarMediaAssetId != null && avatarMediaAssetId.isNotEmpty)
            'avatarMediaAssetId': avatarMediaAssetId,
          if (coverMediaAssetId != null && coverMediaAssetId.isNotEmpty)
            'coverMediaAssetId': coverMediaAssetId,
          if (clearAvatar) 'clearAvatar': true,
          if (clearCover) 'clearCover': true,
        },
      );

  /// Lists only ready, verified images from the signed-in member's connected
  /// Blogger libraries. No local or third-party URL can be attached as profile media.
  Future<Map<String, dynamic>> getOwnedBloggerMedia({String? blogId}) =>
      _request(
        'GET',
        baseUri.resolve('/api/media').replace(queryParameters: {
          if (blogId != null && blogId.isNotEmpty) 'blogId': blogId,
        }),
      );

  Future<Map<String, dynamic>> updateProfileLinks(
    List<Map<String, String>> links,
  ) {
    if (links.length > 5) {
      throw ArgumentError.value(links.length, 'links', 'At most five profile links are allowed');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/profile/links'),
      body: {'links': links},
    );
  }

  /// Loads the privacy-filtered Blogger/native/public-video timeline from Main.
  /// Main currently uses bounded offset pagination; this adapter exposes the
  /// cursor shape expected by the Flutter profile UI without inventing a second API.
  Future<Map<String, dynamic>> getProfilePosts(
    String userId, {
    int limit = 20,
    String? cursor,
    bool mediaOnly = false,
  }) async {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/posts').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rawPosts = response['posts'];
    final rows = rawPosts is List
        ? rawPosts.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
        : <Map<String, dynamic>>[];
    final mapped = rows.map((post) {
      final html = (post['html'] ?? '').toString();
      final content = html
          .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final image = (post['image'] ?? '').toString();
      final video = (post['video'] ?? '').toString();
      return <String, dynamic>{
        ...post,
        'content': content.isNotEmpty ? content : (post['title'] ?? '').toString(),
        'image_url': image,
        'is_video': video.isNotEmpty,
        'media_urls': [
          if (image.isNotEmpty) {'url': image},
          if (video.isNotEmpty) {'url': video},
        ],
        'likes_count': post['likes_count'] ?? 0,
        'replies_count': post['replies_count'] ?? 0,
      };
    }).toList();
    final visible = mediaOnly
        ? mapped.where((post) =>
            (post['image_url'] ?? '').toString().isNotEmpty ||
            post['is_video'] == true).toList()
        : mapped;
    final hasMore = response['hasMore'] == true;
    final nextOffset = offset + rows.length;
    return {
      'data': {
        'posts': visible,
        'has_more': hasMore,
        'next_cursor': hasMore ? '$nextOffset' : '',
      },
    };
  }

  /// Loads replies or reposts authored by a member from Main's unified activity API.
  Future<Map<String, dynamic>> getProfileActivity(
    String userId, {
    required String kind,
    int limit = 20,
    int offset = 0,
  }) async {
    if (!const {'replies', 'reposts'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected replies or reposts');
    }
    if (limit < 1 || limit > 40 || offset < 0 || offset > 10000) {
      throw ArgumentError('Profile activity pagination is invalid');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/activity').replace(queryParameters: {
        'userId': userId,
        'kind': kind,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['activity'] is List
        ? (response['activity'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    return {
      'data': {
        'activity': rows,
        'has_more': response['hasMore'] == true,
        'next_offset': offset + rows.length,
      },
    };
  }

  /// Main returns up to 100 privacy-filtered connections per request.
  Future<Map<String, dynamic>> listProfileConnections(
    String userId, {
    required String kind,
    int limit = 30,
    String? cursor,
  }) async {
    if (!const {'followers', 'following'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected followers or following');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    if (offset < 0 || offset > 10000) {
      throw ArgumentError.value(cursor, 'cursor', 'Offset must be between 0 and 10000');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/$kind').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['members'] is List
        ? (response['members'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    final next = offset + rows.length;
    final hasMore = response['hasMore'] == true;
    return {
      'data': {
        'items': rows,
        'next_cursor': hasMore ? '$next' : '',
        'has_more': hasMore && next > offset,
      },
    };
  }

  Future<Map<String, dynamic>> getFollowState(String targetUserId) async {
    final response = await getProfile(targetUserId);
    final profile = response['data'] as Map;
    return {
      'following': profile['is_following'] == true || profile['is_following'] == 1,
      'pending': profile['follow_status'] == 'pending',
    };
  }

  Future<Map<String, dynamic>> followUser(String targetUserId) =>
      _request('POST', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});

  Future<Map<String, dynamic>> unfollowUser(String targetUserId) =>
      _request('DELETE', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});
  // Keep the client-side UUID rules identical to Backend socialUUIDPattern.
  // The Backend accepts RFC UUID versions 1-8 and the RFC variant bits only.
  bool _isCanonicalAccountId(String id) {
    if (id.length != 36) return false;
    final version = id.codeUnitAt(14);
    final variant = id.codeUnitAt(19);
    if (version < 49 || version > 56) return false;
    if (variant != 56 && variant != 57 && variant != 97 && variant != 98) return false;
    for (var index = 0; index < id.length; index++) {
      if (const {8, 13, 18, 23}.contains(index)) {
        if (id[index] != '-') return false;
        continue;
      }
      final code = id.codeUnitAt(index);
      final isDigit = code >= 48 && code <= 57;
      final isLowerHex = code >= 97 && code <= 102;
      if (!isDigit && !isLowerHex) return false;
      if (index == 14 && !'12345678'.contains(id[index])) return false;
      if (index == 19 && !'89ab'.contains(id[index])) return false;
    }
    return true;
  }
  /// Blocks a Testagram account. The Backend removes both directions of follow.
  Future<Map<String, dynamic>> blockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('POST', baseUri.resolve('/api/blocks'),
        body: {'userId': id});
  }

  /// Removes only the caller's block; previous follows are not restored.
  Future<Map<String, dynamic>> unblockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/blocks'),
        body: {'userId': id}, includeDeleteBody: true);
  }

  /// Reads the canonical federation preference through the public Backend API.
  /// The Testagram native access token is attached by the shared authenticated request path.
  Future<Map<String, dynamic>> getMyFederationPreference() =>
      _request('GET', baseUri.resolve('/api/me/federation'));

  /// Updates federation opt-in. Backend remains authoritative for account
  /// status, discoverability, privacy and rollout eligibility.
  Future<Map<String, dynamic>> updateMyFederationPreference({required bool enabled}) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/federation'),
        body: {'enabled': enabled},
      );

  /// Reads explicit opt-in settings for Testagram social activity emails.
  Future<Map<String, dynamic>> getMyEmailNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/email-notifications'));

  /// Saves granular consent for new-follower and new-post email notifications.
  Future<Map<String, dynamic>> updateMyEmailNotificationPreferences({
    required bool newFollowerEmailEnabled,
    required bool newPostEmailEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/email-notifications'),
        body: {
          'new_follower_email_enabled': newFollowerEmailEnabled,
          'new_post_email_enabled': newPostEmailEnabled,
        },
      );

  /// Lists remote ActivityPub and Bluesky authors followed by this native
  /// Testagram account. Remote identities remain distinct from local accounts.
  Future<Map<String, dynamic>> listRemoteAuthorSubscriptions() =>
      _request('GET', baseUri.resolve('/api/federation/subscriptions'));

  /// Subscribes to a canonical ActivityPub actor URI or Bluesky DID.
  /// The Backend/Federation services verify the identity before it is feed-eligible.
  Future<Map<String, dynamic>> subscribeRemoteAuthor({
    required String protocol,
    required String identity,
    String handle = '',
  }) {
    final normalizedProtocol = protocol.trim().toLowerCase();
    final normalizedIdentity = identity.trim();
    final normalizedHandle = handle.trim();
    if (normalizedProtocol == 'activitypub') {
      final uri = Uri.tryParse(normalizedIdentity);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
          uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
          normalizedIdentity.length > 2048) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical HTTPS ActivityPub actor URI');
      }
    } else if (normalizedProtocol == 'bluesky') {
      if (!RegExp(r'^did:(plc:[a-z2-7]{24}|web:[^\s/?#@]+)$').hasMatch(normalizedIdentity) ||
          normalizedIdentity.length > 512) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical Bluesky DID');
      }
    } else {
      throw ArgumentError.value(protocol, 'protocol', 'Protocol must be activitypub or bluesky');
    }
    if (normalizedHandle.length > 256) {
      throw ArgumentError.value(handle, 'handle', 'Remote display handle is too long');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/federation/subscriptions'),
      body: {
        'protocol': normalizedProtocol,
        'identity': normalizedIdentity,
        if (normalizedHandle.isNotEmpty) 'handle': normalizedHandle,
      },
    );
  }

  /// Removes only this user's remote-author subscription.
  Future<Map<String, dynamic>> unsubscribeRemoteAuthor(String subscriptionId) {
    final id = subscriptionId.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(id)) {
      throw ArgumentError.value(subscriptionId, 'subscriptionId', 'Invalid subscription UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/federation/subscriptions/$id'));
  }

  /// Reads the authenticated user's wallet from the native Backend ledger.
  Future<Map<String, dynamic>> getWalletBalance({String currency = 'KES'}) =>
      callCapability('testagram.wallet.balance', input: {'currency': currency});

  /// Lists the authenticated user's wallet transactions (Backend maximum: 100).
  Future<Map<String, dynamic>> listWalletTransactions({int limit = 50}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    return callCapability('testagram.wallet.transactions.list', input: {'limit': limit});
  }

  /// Resolves a recipient username before the user confirms a transfer.
  Future<Map<String, dynamic>> resolveWalletRecipient(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (normalized.length < 2 || normalized.length > 30) {
      throw ArgumentError.value(username, 'username', 'Enter a valid recipient username');
    }
    return callCapability('testagram.wallet.recipient.resolve', input: {'username': normalized});
  }

  /// Transfers funds using a client-generated idempotency key.
  Future<Map<String, dynamic>> transferWalletFunds({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty || normalizedAmount == null ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.transfer', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note,
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Looks up a previously submitted transfer by its sender-scoped idempotency key.
  /// This is read-only and is used to reconcile a lost response after app restart.
  Future<Map<String, dynamic>> getWalletTransferStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability(
      'testagram.wallet.transfer.status',
      input: {'idempotency_key': key},
    );
  }

  /// Sends a creator tip from the authenticated user's KES wallet.
  /// The Backend records it as a distinct, idempotent ledger transfer.
  Future<Map<String, dynamic>> tipWalletCreator({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty ||
        normalizedAmount == null ||
        idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.tip', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Starts a KES-only M-Pesa STK Push. Settlement is confirmed asynchronously
  /// by the signed provider callback; a successful request is not a credit.
  Future<Map<String, dynamic>> requestMpesaTopUp({
    required String phone,
    required int amountKes,
    required String idempotencyKey,
  }) {
    if (amountKes < 10 || amountKes > 150000 ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128) {
      throw ArgumentError('Amount or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.mpesa.stk_push', input: {
      'phone': phone.trim(),
      'amount_kes': amountKes,
      'currency': 'KES',
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Reads the server-side settlement state for an M-Pesa checkout request.
  Future<Map<String, dynamic>> getMpesaTopUpStatus(String checkoutRequestId) {
    if (checkoutRequestId.trim().isEmpty || checkoutRequestId.length > 128) {
      throw ArgumentError.value(checkoutRequestId, 'checkoutRequestId');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {
      'checkout_request_id': checkoutRequestId.trim(),
    });
  }

  /// Recovers an ambiguous M-Pesa attempt by its owner-scoped idempotency key.
  Future<Map<String, dynamic>> getMpesaTopUpAttemptStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {'idempotency_key': key});
  }
  /// Native Backend conversation list. Only active memberships are returned.
  Future<Map<String, dynamic>> listConversations({int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return callCapability('testagram.conversations.list', input: {'limit': limit});
  }

  /// Creates or reuses a one-to-one conversation. Group creation remains
  /// disabled until the Backend exposes explicit invitation acceptance.
  Future<Map<String, dynamic>> createConversation(List<String> memberIds, {String title = ''}) {
    if (memberIds.length != 1) {
      throw ArgumentError.value(memberIds, 'memberIds', 'Provide exactly one recipient');
    }
    return callCapability('testagram.conversations.create', input: {
      'member_ids': memberIds,
      if (title.trim().isNotEmpty) 'title': title.trim(),
    });
  }

  /// Lists encrypted message envelopes for an active conversation membership.
  Future<Map<String, dynamic>> listMessages(String conversationId, {int limit = 50, String? cursor}) {
    if (conversationId.trim().isEmpty || limit < 1 || limit > 100) {
      throw ArgumentError('Conversation ID or message limit is invalid');
    }
    return callCapability('testagram.messages.list', input: {
      'conversation_id': conversationId.trim(),
      'limit': limit,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    });
  }

  /// Writes a message only after the caller has encrypted it locally.
  /// This method accepts ciphertext and never accepts plaintext body text.
  Future<Map<String, dynamic>> sendEncryptedMessage({
    required String conversationId,
    required String ciphertext,
    required String nonce,
    required String clientMessageId,
    required int epoch,
    String aad = '',
  }) {
    if (conversationId.trim().isEmpty || ciphertext.isEmpty || nonce.isEmpty ||
        clientMessageId.trim().isEmpty || epoch < 1) {
      throw ArgumentError('Encrypted message envelope is incomplete');
    }
    return callCapability('testagram.messages.send_encrypted', input: {
      'conversation_id': conversationId.trim(),
      'ciphertext': ciphertext,
      'nonce': nonce,
      'client_message_id': clientMessageId.trim(),
      'e2ee_epoch': epoch,
      'aad': aad,
    });
  }

  Future<Map<String, dynamic>> deleteMessage(String messageId) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.delete', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> reactToMessage({
    required String messageId,
    String reaction = '❤️',
    bool remove = false,
  }) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    final emoji = reaction.trim();
    if (emoji.isEmpty || emoji.length > 32) throw ArgumentError.value(reaction, 'reaction');
    return callCapability('testagram.messages.react', input: {
      'message_id': messageId.trim(),
      'reaction': emoji,
      'remove': remove,
    });
  }
  Future<Map<String, dynamic>> markMessageRead(String messageId) {
    if (messageId.trim().isEmpty) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.mark_read', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> listConversationCalls(String conversationId) {
    if (conversationId.trim().isEmpty) throw ArgumentError.value(conversationId, 'conversationId');
    return callCapability('testagram.calls.list', input: {'conversation_id': conversationId.trim()});
  }

  Future<Map<String, dynamic>> getCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.get', input: {'call_id': callId.trim()});
  }

  /// Creates a one-to-one P2P session and returns scoped signaling and TURN credentials.
  /// A ringing session is not connected media until WebRTC reaches a connected state.
  Future<Map<String, dynamic>> createCallSession(String conversationId, {String kind = 'video'}) {
    if (conversationId.trim().isEmpty || !const {'voice', 'video'}.contains(kind)) {
      throw ArgumentError('Call session parameters are invalid');
    }
    return callCapability('testagram.calls.create', input: {
      'conversation_id': conversationId.trim(),
      'kind': kind,
    });
  }

  Future<Map<String, dynamic>> joinCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.join', input: {'call_id': callId.trim()});
  }

  /// Renews the short-lived signaling ticket for an active call participant.
  /// The Backend rechecks call membership and issues fresh TURN credentials.
  Future<Map<String, dynamic>> getCallMediaToken(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.media.token', input: {'call_id': callId.trim()});
  }

  Future<Map<String, dynamic>> endCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.end', input: {'call_id': callId.trim()});
  }

  /// Lists live Audio Spaces using the canonical Backend authorization boundary.
  Future<Map<String, dynamic>> listLiveAudioSpaces() =>
      callCapability('testagram.audio_spaces.list_live');

  Future<Map<String, dynamic>> getAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.get', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> getMyAudioSpaceStatus(String spaceId) =>
      callCapability('testagram.audio_spaces.my_status', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> createAudioSpace({
    required String title,
    String description = '',
    int maxAudience = 1000,
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000 ||
        maxAudience < 2 || maxAudience > 10000) {
      throw ArgumentError('Audio Space title, description or audience limit is invalid');
    }
    return callCapability('testagram.audio_spaces.create', input: {
      'title': name,
      'description': description.trim(),
      'max_audience': maxAudience,
    });
  }

  Future<Map<String, dynamic>> joinAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.join', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> leaveAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.leave', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> requestAudioSpaceSpeaker(String spaceId) =>
      callCapability('testagram.audio_spaces.request_speaker', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> listAudioSpaceSpeakerRequests(String spaceId) =>
      callCapability('testagram.audio_spaces.pending_speaker_requests', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> decideAudioSpaceSpeaker({
    required String spaceId,
    required String userId,
    required bool approve,
  }) {
    if (userId.trim().isEmpty || userId.length > 64) {
      throw ArgumentError.value(userId, 'userId');
    }
    return callCapability('testagram.audio_spaces.decide_speaker', input: {
      'space_id': _requiredSpaceId(spaceId),
      'user_id': userId.trim(),
      'decision': approve ? 'approved' : 'denied',
    });
  }

  Future<Map<String, dynamic>> updateAudioSpace({
    required String spaceId,
    required String title,
    String description = '',
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000) {
      throw ArgumentError('Audio Space update is invalid');
    }
    return callCapability('testagram.audio_spaces.update', input: {
      'space_id': _requiredSpaceId(spaceId),
      'title': name,
      'description': description.trim(),
    });
  }

  Future<Map<String, dynamic>> endAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.end', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> sendAudioSpaceSuperchat({
    required String spaceId,
    required String message,
    required String amount,
    required String idempotencyKey,
  }) {
    if (message.trim().isEmpty || utf8.encode(message.trim()).length > 280 ||
        amount.trim().isEmpty || idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128) {
      throw ArgumentError('Audio Space Super Chat details are invalid');
    }
    return callCapability('testagram.audio_spaces.superchat', input: {
      'space_id': _requiredSpaceId(spaceId),
      'message': message.trim(),
      'amount': amount.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  String _requiredSpaceId(String value) {
    final id = value.trim();
    if (id.isEmpty || id.length > 64) throw ArgumentError.value(value, 'spaceId');
    return id;
  }

  /// Follow-request moderation uses Main's canonical follow-request handlers.
  Future<Map<String, dynamic>> listFollowRequests() async {
    final response = await _request('GET', baseUri.resolve('/api/follow-requests'));
    final rows = response['requests'] is List
        ? (response['requests'] as List).whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'user_id': row['requester_id'] ?? row['user_id']};
          }).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': rows}};
  }

  Future<Map<String, dynamic>> acceptFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'accept'});
  }

  Future<Map<String, dynamic>> rejectFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'reject'});
  }

  Future<Map<String, dynamic>> getPostPoll(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/poll'));
  }

  Future<Map<String, dynamic>> getPostReactionState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reaction'));
  }

  Future<Map<String, dynamic>> getPostRepostState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reposts'));
  }

  Future<Map<String, dynamic>> getPublicFeed({int limit = 20, String? before}) {
    if (limit < 1 || limit > 50) throw ArgumentError.value(limit, 'limit');
    final query = <String, String>{'limit': '$limit'};
    if (before != null && before.trim().isNotEmpty) query['before'] = before.trim();
    return _request('GET', baseUri.resolve('/api/feed/public').replace(queryParameters: query));
  }

  String _requiredThreadId(String value) {
    final id = value.trim();
    if (!_isCanonicalAccountId(id.toLowerCase())) {
      throw ArgumentError.value(value, 'threadId', 'Invalid Testagram thread UUID');
    }
    return id.toLowerCase();
  }

  Future<Map<String, dynamic>> getThread(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> deleteThread(String threadId) =>
      _request('DELETE', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> listThreadLikes(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadLikeState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes/state'));

  Future<Map<String, dynamic>> listThreadReposts(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadRepostState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts/state'));

  Future<Map<String, dynamic>> getThreadLikeStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/likes/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadRepostStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/reposts/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadBookmarkStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/bookmarks/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getBrowsingHistory() =>
      _request('GET', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> recordBrowsingHistory({
    required String entityType,
    required String entityId,
    Map<String, dynamic> metadata = const {},
  }) {
    if (!const {'post', 'thread', 'video'}.contains(entityType.trim().toLowerCase()) ||
        entityId.trim().isEmpty || entityId.length > 64) {
      throw ArgumentError('Browsing history item is invalid');
    }
    return _request('POST', baseUri.resolve('/api/social/history'), body: {
      'entity_type': entityType.trim().toLowerCase(),
      'entity_id': entityId.trim(),
      'metadata': metadata,
    });
  }

  Future<Map<String, dynamic>> clearBrowsingHistory() =>
      _request('DELETE', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> listOwnedMedia() =>
      _request('POST', baseUri.resolve('/api/media/list'), body: const {});

  Future<Map<String, dynamic>> getPrivateMediaDownloadUrl(String key) {
    if (key.trim().isEmpty || key.length > 1024) throw ArgumentError.value(key, 'key');
    return _request('POST', baseUri.resolve('/api/media/private-download-url'),
        body: {'key': key.trim()});
  }

  /// Calls a first-party Backend capability. Product data never bypasses
  /// the Backend and the Testagram native access token is attached by the shared request path.
  Future<List<Map<String, dynamic>>> getCreatorVideoChannels() async {
    final result = await _request('GET', baseUri.resolve('/api/video/channels'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator channel list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> getPublicVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/video/channels/$id'),
      authenticated: false,
    );
  }

  Future<Map<String, dynamic>> subscribeToCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<Map<String, dynamic>> unsubscribeFromCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<List<Map<String, dynamic>>> getCreatorVideos() async {
    final result = await _request('GET', baseUri.resolve('/api/video/uploads'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator video list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> createCreatorVideoChannel({
    required String handle,
    required String name,
    String description = '',
  }) {
    final normalizedHandle = handle.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final normalizedName = name.trim();
    final validHandle = normalizedHandle.length >= 3 && normalizedHandle.length <= 40 &&
        normalizedHandle.split('').every((character) => RegExp(r'[a-z0-9._-]').hasMatch(character));
    if (!validHandle || normalizedName.isEmpty || normalizedName.length > 120 || description.length > 2000) {
      throw ArgumentError('Enter a valid channel handle, name and description.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels'),
      body: {
        'handle': normalizedHandle,
        'name': normalizedName,
        'description': description.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> uploadCreatorVideo({
    required String filePath,
    required String channelId,
    required String title,
    String description = '',
  }) async {
    final normalizedTitle = title.trim();
    final filename = filePath.split('/').last;
    final extension = filename.contains('.') ? filename.substring(filename.lastIndexOf('.')).toLowerCase() : '';
    if (filePath.trim().isEmpty || channelId.trim().isEmpty || normalizedTitle.isEmpty ||
        normalizedTitle.length > 200 || description.length > 4000 ||
        !const {'.mp4', '.mov', '.mkv', '.webm'}.contains(extension)) {
      throw ArgumentError('Choose a valid MP4, MOV, MKV or WebM video and enter its title.');
    }
    Future<http.Response> send({bool forceRefresh = false}) async {
      final request = http.MultipartRequest('POST', baseUri.resolve('/api/video/uploads'))
        ..headers.addAll(await _headers(forceRefresh: forceRefresh))
        ..fields['channel_id'] = channelId
        ..fields['title'] = normalizedTitle
        ..fields['description'] = description.trim()
        ..fields['visibility'] = 'private'
        ..files.add(await http.MultipartFile.fromPath('video', filePath));
      final streamed = await _client.send(request).timeout(const Duration(hours: 2));
      return http.Response.fromStream(streamed);
    }
    http.Response response;
    try {
      response = await send();
      if (response.statusCode == 401) response = await send(forceRefresh: true);
    } on TimeoutException {
      throw const BackendApiException('Upload status is unknown after the connection timed out. Do not retry the same file until the upload has been checked.');
    } on http.ClientException {
      throw const BackendApiException('The upload connection was interrupted. Its final status is unknown; do not retry the same file until it has been checked.');
    }
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> getCreatorVideoStatus(String videoId) {
    return _request('GET', baseUri.resolve('/api/video/uploads/$videoId'));
  }

  Future<Map<String, dynamic>> publishCreatorVideo(String videoId) {
    return _request('POST', baseUri.resolve('/api/video/uploads/$videoId/publish'));
  }

  Future<void> deleteCreatorVideo(String videoId) async {
    final id = videoId.trim();
    final parts = id.split('-');
    final validId = parts.length == 5 &&
        parts[0].length == 8 &&
        parts[1].length == 4 &&
        parts[2].length == 4 &&
        parts[3].length == 4 &&
        parts[4].length == 12 &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(parts.join());
    if (!validId) {
      throw ArgumentError.value(videoId, 'videoId', 'A valid video ID is required.');
    }
    await _request('DELETE', baseUri.resolve('/api/video/uploads/$id'));
  }

  Future<List<String>> getCreatorVideoChannelSubscriptions() async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/video/subscriptions'),
    );
    final items = response['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => (item['channel_id'] ?? '').toString())
        .where((id) => _isCanonicalAccountId(id))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> getVideoFeed() async {
    // The TV feed is public. Do not make anonymous viewing depend on a
    // native account token; the Backend enforces visibility on the feed.
    final response = await _retrySafeReadDuringWake(() => _client.get(
      baseUri.resolve('/api/video/feed'),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 120)));
    return _decodeList(response);
  }

  Uri videoManifestUri(String videoId) =>
      baseUri.resolve('/api/video/uploads/$videoId/manifest');

  // Manifest and HLS segment access is authorized by the short-lived,
  // video-scoped playback token in the Backend redirect, not account identity.
  Future<Map<String, String>> videoPlaybackHeaders() async => const {};

  Future<void> recordVideoView(String videoId, String session) async {
    if (session.length < 8 ||
        session.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(session)) {
      throw ArgumentError.value(session, 'session', 'Invalid playback session identifier');
    }
    final response = await _client.post(
      baseUri.resolve('/api/video/uploads/$videoId/view'),
      headers: {
        'Accept': 'application/json',
        'X-Playback-Session': session,
      },
    ).timeout(const Duration(seconds: 120));
    _decodeObject(response);
  }
  Future<bool> likeVideo(String videoId) async {
    final result = await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/like'));
    return result['liked'] == true;
  }

  Future<List<Map<String, dynamic>>> getVideoComments(String videoId) =>
      _requestList(baseUri.resolve('/api/video/uploads/$videoId/comments'));

  Future<void> addVideoComment(String videoId, String body) async {
    final value = body.trim();
    if (value.isEmpty || value.length > 4000) {
      throw const BackendApiException('Comments must contain 1–4000 characters.');
    }
    await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/comments'),
        body: {'body': value});
  }

  Future<List<Map<String, dynamic>>> _requestList(Uri uri) async {
    Future<http.Response> send({bool forceRefresh = false}) async =>
        _client.get(uri, headers: await _headers(forceRefresh: forceRefresh))
            .timeout(const Duration(seconds: 120));
    var forceRefresh = false;
    var response = await send();
    if (response.statusCode == 401) {
      forceRefresh = true;
      response = await send(forceRefresh: true);
    }
    response = await _retrySafeReadDuringWake(
      () => send(forceRefresh: forceRefresh),
      initialResponse: response,
    );
    return _decodeList(response);
  }

  // All read-only API surfaces share the same bounded recovery behavior.
  // The edge has already attempted the provider wake; these retries allow a
  // slow application/database cold start to finish without replaying writes.
  Future<http.Response> _retrySafeReadDuringWake(
    Future<http.Response> Function() send, {
    http.Response? initialResponse,
  }) async {
    var response = initialResponse ?? await send();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfterSeconds =
          _retryAfterSeconds(response) ?? (2 << retryIndex);
      if (retryAfterSeconds > 30) break;
      if (retryAfterSeconds > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
      }
      response = await send();
    }
    return response;
  }

  List<Map<String, dynamic>> _decodeList(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid list response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['message'] ?? decoded['error'] ?? 'Video request failed').toString()
          : ['Video request failed (', response.statusCode, ').'].join();
      throw BackendApiException(message, statusCode: response.statusCode);
    }
    if (decoded is! List) {
      throw const BackendApiException('The server returned an invalid list response.');
    }
    return decoded.whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<Map<String, dynamic>> callCapability(
    String capability, {
    Map<String, dynamic> input = const {},
  }) {
    if (capability.trim().isEmpty || capability.length > 128) {
      throw ArgumentError.value(capability, 'capability', 'Invalid capability name');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/capability'),
      body: {'capability': capability, 'input': input},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    Map<String, String> extraHeaders = const {},
    bool authenticated = true,
    bool includeDeleteBody = false,
    void Function(int statusCode)? onResponseStatus,
  }) async {
    Future<http.Response> send(
      Map<String, String> headers, {
      Duration timeout = const Duration(seconds: 120),
    }) async {
      try {
        // InstaBox can hold the first public-port request while an idle-paused
        // machine resumes and the app listener becomes ready. Its documented
        // cold-start window can exceed the old 20-second client timeout.
        switch (method) {
          case 'GET':
            return await _client.get(uri, headers: headers).timeout(timeout);
          case 'POST':
            return await _client.post(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'PUT':
            return await _client.put(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'DELETE':
            return await _client.delete(uri, headers: headers,
              body: includeDeleteBody ? jsonEncode(body ?? {}) : null).timeout(timeout);
          default:
            throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');
        }
      } on TimeoutException {
        throw const BackendApiException(
          'The request timed out. Check your connection and try again.',
        );
      } on http.ClientException {
        throw const BackendApiException(
          'Could not connect to Testagram. Check your connection.',
        );
      }
    }

    Map<String, String> headers = {
      if (authenticated) ...await _headers() else 'Accept': 'application/json',
      ...extraHeaders,
      if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
    };
    var response = await send(headers);

    // Native access tokens are short-lived. Retry exactly once after the
    // shared session manager rotates the refresh token. Backend auth rejects
    // before executing protected handlers, so this retry cannot duplicate a
    // successfully applied product mutation.
    if (authenticated && response.statusCode == 401) {
      headers = {
        ...await _headers(forceRefresh: true),
        ...extraHeaders,
        if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
      };
      response = await send(headers);
    }

    // An idle InstaBox machine is woken by the real request through the
    // Cloudflare gateway. The gateway marks recovery responses explicitly and
    // supplies Retry-After. Retry once only for safe reads or requests carrying
    // an endpoint-supported Idempotency-Key; never duplicate an arbitrary POST.
    final hasIdempotencyKey = headers.entries.any((entry) =>
        entry.key.toLowerCase() == 'idempotency-key' && entry.value.trim().isNotEmpty);
    // Keep mutation replay narrowly scoped. A generic Idempotency-Key never
    // makes an arbitrary write safe to replay at the client or edge.
    final idempotentPostCreate = method == 'POST' &&
        uri.path == '/api/social/posts' &&
        hasIdempotencyKey;
    // These POST capabilities are read-only lookups. The capability endpoint
    // uses POST for transport, but these exact names perform no product writes;
    // replaying the identical body after the edge confirms readiness is safe.
    final safeReadCapability = method == 'POST' &&
        uri.path == '/api/capability' &&
        const {
          'testagram.wallet.transactions.list',
          'testagram.wallet.transfer.status',
          'testagram.wallet.mpesa.status',
          'testagram.wallet.recipient.resolve',
        }.contains(body?['capability']);
    final replaySafe =
        const {'GET', 'HEAD', 'OPTIONS'}.contains(method) ||
        idempotentPostCreate ||
        safeReadCapability;
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'attempted' &&
        replaySafe) {
      // A genuine request is the InstaBox native wake-on-use trigger. Allow a
      // short, bounded cold-start window for safe reads and the one endpoint
      // whose POST contract guarantees idempotent replay. Never loop forever
      // or wait through a provider max-run cooldown.
      for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
        final retryAfterSeconds =
            _retryAfterSeconds(response) ?? (2 << retryIndex);
        if (retryAfterSeconds > 30) break;
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
        if (response.statusCode != 503 ||
            response.headers['x-testagram-recovery'] != 'attempted') {
          break;
        }
      }
    }
    // The edge deliberately does not replay POST capabilities. Once it marks
    // the machine/application ready, retry only the exact read-only capability
    // allowlist above. Never replay STK Push, transfers, or arbitrary writes.
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready' &&
        safeReadCapability) {
      final retryAfterSeconds = _retryAfterSeconds(response) ?? 1;
      if (retryAfterSeconds <= 30) {
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
      }
    }
    onResponseStatus?.call(response.statusCode);
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready') {
      throw const BackendApiException(
        'Testagram is awake and ready. Check whether the action completed before submitting it again.',
        statusCode: 503,
        code: 'API_ORIGIN_RETRY_READY',
        retryAfter: Duration(seconds: 1),
      );
    }
    return _decodeObject(response);
  }

  Future<Map<String, String>> _headers({bool forceRefresh = false}) async {
    final token = await getAccessToken(forceRefresh: forceRefresh);
    if (token == null || token.trim().isEmpty) {
      throw const BackendApiException('Your session has expired. Sign in again.', statusCode: 401);
    }
    return {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  int? _retryAfterSeconds(http.Response response) {
    final value = int.tryParse(response.headers['retry-after']?.trim() ?? '');
    return value != null && value >= 0 ? value : null;
  }

  Map<String, dynamic> _decodeObject(http.Response response) {
    // HTTP 204 is a successful response with no representation. Treat it as
    // an empty object so DELETE endpoints do not fail JSON decoding.
    if (response.statusCode == 204 ||
        (response.statusCode >= 200 && response.statusCode < 300 && response.body.trim().isEmpty)) {
      return <String, dynamic>{};
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = decoded is Map
          ? (decoded['message'] ?? (error is Map ? error['message'] : error))?.toString()
          : null;
      final retryAfterSeconds = _retryAfterSeconds(response);
      final isMachineRecovery = response.statusCode == 503 &&
          response.headers['x-testagram-recovery'] == 'attempted';
      final errorCode = error is Map
          ? error['code']?.toString()
          : isMachineRecovery && error is String
              ? error
              : null;
      final readableMessage = isMachineRecovery
          ? (retryAfterSeconds != null && retryAfterSeconds > 30
              ? 'Testagram is temporarily unavailable. Please try again in $retryAfterSeconds seconds.'
              : 'Testagram is waking up. Please try again shortly.')
          : (message?.isNotEmpty == true ? message! : 'Request failed. Please try again.');
      throw BackendApiException(
        readableMessage,
        statusCode: response.statusCode,
        code: errorCode,
        retryAfter: retryAfterSeconds == null ? null : Duration(seconds: retryAfterSeconds),
      );
    }
    if (decoded is Map<String, dynamic>) return decoded;
    throw const BackendApiException('The server returned an unexpected response.');
  }

  void close() => _client.close();
}

class BackendApiException implements Exception {
  const BackendApiException(this.message, {this.statusCode, this.code, this.retryAfter});
  final String message;
  final int? statusCode;
  /// Stable machine-readable Backend error code, when supplied by the API.
  final String? code;
  /// Server-provided wait before retrying a temporarily unavailable service.
  final Duration? retryAfter;

  @override
  String toString() => message;
}).hasMatch(normalizedBlogId)) {
      throw ArgumentError.value(blogId, 'blogId', 'Invalid connected Blogger blog');
    }
    if (normalizedPostKey.isEmpty || normalizedPostKey.length > 2048) {
      throw ArgumentError.value(originalPostKey, 'originalPostKey', 'Invalid canonical post key');
    }
    if (normalizedTitle.isEmpty || normalizedTitle.length > 300 ||
        normalizedAuthor.isEmpty || normalizedAuthor.length > 160) {
      throw ArgumentError('The original post title and author are required for a quote.');
    }
    if (normalizedContent.isEmpty || normalizedContent.runes.length > 5000) {
      throw ArgumentError.value(content, 'content', 'Quote must contain 1-5,000 characters');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{16,128}
    final id = reviewId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(reviewId, 'reviewId', 'Invalid pre-publication review UUID');
    }
    return _request('GET', baseUri.resolve('/api/social/moderation/reviews/${Uri.encodeComponent(id)}'));
  }

  /// Resolves a canonical Blogger, native Testagram or public-video metadata post
  /// through Main's privacy-filtered detail endpoint.
  Future<Map<String, dynamic>> getPost(String postId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/posts').replace(queryParameters: {'postKey': postId}),
    );
    final raw = response['post'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid post detail response.');
    }
    final post = Map<String, dynamic>.from(raw);
    final html = (post['content'] ?? '').toString();
    final content = html
        .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ').trim();
    return {
      'data': {
        ...post,
        'content': content,
        'image_url': (post['image_url'] ?? '').toString(),
        'profiles': post['profiles'] is Map
            ? Map<String, dynamic>.from(post['profiles'] as Map)
            : <String, dynamic>{},
      },
    };
  }

  /// Main records views against canonical post keys with daily viewer de-duplication.
  Future<Map<String, dynamic>> recordPostView(String postId) =>
      _request('POST', baseUri.resolve('/api/post-views'),
          body: {'postKeys': [postId]});

  Future<Map<String, dynamic>> getPostInteractionSummary(String postId) async {
    final payload = await getFeedEngagement([postId]);
    final rawData = payload['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : payload;
    final rawReactions = data['reactions'];
    final rawReposts = data['reposts'];
    final rawQuotes = data['quotes'];
    final reaction = rawReactions is Map && rawReactions[postId] is Map
        ? Map<String, dynamic>.from(rawReactions[postId] as Map)
        : <String, dynamic>{};
    final repost = rawReposts is Map && rawReposts[postId] is Map
        ? Map<String, dynamic>.from(rawReposts[postId] as Map)
        : <String, dynamic>{};
    final quote = rawQuotes is Map && rawQuotes[postId] is Map
        ? Map<String, dynamic>.from(rawQuotes[postId] as Map)
        : <String, dynamic>{};
    var bookmarked = false;
    try {
      final saved = await _request('GET', baseUri.resolve('/api/bookmarks'));
      final rows = saved['bookmarks'];
      bookmarked = rows is List && rows.any((row) =>
          row is Map && row['post_key']?.toString() == postId);
    } on BackendApiException catch (error) {
      if (error.statusCode != 401 && error.statusCode != 403) rethrow;
    }
    return {
      'data': {
        'likes': reaction['count'] ?? 0,
        'is_liked': reaction['liked'] == true,
        'reposts': repost['count'] ?? 0,
        'is_reposted': repost['reposted'] == true,
        'quotes': quote['count'] ?? 0,
        'is_bookmarked': bookmarked,
      },
    };
  }

  Future<Map<String, dynamic>> reactToPost(String postId, {String emoji = '❤️'}) =>
      _socialApi.setPostLiked(postId, liked: true);

  Future<Map<String, dynamic>> removePostReaction(String postId) =>
      _socialApi.setPostLiked(postId, liked: false);

  Future<Map<String, dynamic>> repostPost(String postId, {String quote = ''}) =>
      _socialApi.setPostReposted(postId, reposted: true);

  Future<Map<String, dynamic>> removePostRepost(String postId) =>
      _socialApi.setPostReposted(postId, reposted: false);

  Future<Map<String, dynamic>> bookmarkPost(String postId) =>
      _request('POST', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> removePostBookmark(String postId) =>
      _request('DELETE', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> listPostReplies(String postId, {int limit = 50}) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _socialApi.getPostComments(postId);
    final raw = response['comments'];
    final items = raw is List
        ? raw.whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'content': row['body'] ?? row['content'] ?? ''};
          }).take(limit).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': items}};
  }

  Future<Map<String, dynamic>> listPostInteractions(
    String postId, {
    required String kind,
    int limit = 100,
  }) async {
    if (!const {'likes', 'reposts', 'quotes'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Unsupported post interaction kind');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/post-interactions').replace(queryParameters: {
        'postKey': postId,
        'kind': kind,
        'limit': '$limit',
      }),
    );
    return {'data': response};
  }

  Future<Map<String, dynamic>> createPostReply(String postId, String content) =>
      _socialApi.createPostComment(postId, content);

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _socialApi.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      );

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _socialApi.resolvePublicBloggerVideo(postKey);

  /// Reads Testagram engagement for canonical Blogger post URLs as well as native posts.
  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) =>
      _socialApi.getFeedEngagement(postKeys);

  /// Sets a like against the canonical post key used by the unified social feed.
  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _socialApi.setPostLiked(postKey, liked: liked);

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _socialApi.setPostReposted(postKey, reposted: reposted);

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _socialApi.getPostComments(postKey);

  @override
  Future<Map<String, dynamic>> createPostComment(String postKey, String body) =>
      _socialApi.createPostComment(postKey, body);

  /// Returns public hashtag topics ordered by distinct-post volume over seven days.
  Future<Map<String, dynamic>> getTrendingHashtags({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/trending').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Returns globally trending public discussion words from the last seven days.
  Future<Map<String, dynamic>> getTrendingWords({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/trends/words').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Loads a privacy-filtered, cursor-paginated hashtag timeline.
  Future<Map<String, dynamic>> getHashtagTimeline(
    String tag, {
    int limit = 20,
    String? cursor,
  }) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}').replace(
        queryParameters: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'before': cursor,
        },
      ),
    );
  }

  /// Follows a hashtag as a private viewer-interest signal for Explore.
  Future<Map<String, dynamic>> followHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'POST',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
      body: const {},
    );
  }

  /// Removes the current viewer's hashtag-interest signal.
  Future<Map<String, dynamic>> unfollowHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'DELETE',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
    );
  }

  String _normalizeHashtag(String tag) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    return normalized;
  }

  Future<Map<String, dynamic>> search({
    required String query,
    String kind = 'all',
    int limit = 20,
    String? from,
    String? since,
    String? until,
    String? language,
    String sort = 'latest',
    bool mediaOnly = false,
    bool videoOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/search').replace(queryParameters: {
        'q': query,
        'kind': kind,
        'limit': '$limit',
        'sort': sort,
        if (from != null && from.trim().isNotEmpty)
          'from': from.trim().replaceFirst(RegExp(r'^@'), ''),
        if (since != null && since.trim().isNotEmpty) 'since': since.trim(),
        if (until != null && until.trim().isNotEmpty) 'until': until.trim(),
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim().toLowerCase(),
        if (mediaOnly) 'media_only': 'true',
        if (videoOnly) 'video_only': 'true',
      }));

  Future<Map<String, dynamic>> listPolls({int limit = 20, int offset = 0}) =>
      _request('GET', baseUri.resolve('/api/social/polls').replace(queryParameters: {
        'limit': '$limit',
        'offset': '$offset',
      }));

  Future<Map<String, dynamic>> getPoll(String pollId) =>
      _request('GET', baseUri.resolve('/api/social/polls/$pollId'));

  Future<Map<String, dynamic>> createPoll({
    required String question,
    String description = '',
    required List<String> options,
    DateTime? endsAt,
    String mediaObjectKey = '',
  }) =>
      _request('POST', baseUri.resolve('/api/social/polls'), body: {
        'question': question,
        'description': description,
        'options': options,
        if (endsAt != null) 'ends_at': endsAt.toUtc().toIso8601String(),
        if (mediaObjectKey.isNotEmpty) 'media_object_key': mediaObjectKey,
      });

  Future<Map<String, dynamic>> votePoll(String pollId, String optionId) =>
      _request('POST', baseUri.resolve('/api/social/polls/$pollId/vote'),
          body: {'option_id': optionId});

  Future<Map<String, dynamic>> getMyNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/notification-preferences'));

  Future<Map<String, dynamic>> updateMyNotificationPreferences({
    bool? pushSocialEnabled,
    bool? pushWalletEnabled,
    bool? pushMessagesEnabled,
    bool? pushCommerceEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/notification-preferences'),
        body: {
          if (pushSocialEnabled != null) 'push_social_enabled': pushSocialEnabled,
          if (pushWalletEnabled != null) 'push_wallet_enabled': pushWalletEnabled,
          if (pushMessagesEnabled != null) 'push_messages_enabled': pushMessagesEnabled,
          if (pushCommerceEnabled != null) 'push_commerce_enabled': pushCommerceEnabled,
        },
      );

  /// Registers or refreshes this authenticated account's provider token.
  /// The Backend encrypts the token and never returns it in API responses.
  Future<Map<String, dynamic>> registerPushDevice({
    required String platform,
    required String provider,
    required String token,
  }) {
    final normalizedPlatform = platform.trim().toLowerCase();
    final normalizedProvider = provider.trim().toLowerCase();
    final normalizedToken = token;
    if (!const {'android', 'ios'}.contains(normalizedPlatform) ||
        (normalizedPlatform == 'android' && normalizedProvider != 'fcm') ||
        (normalizedPlatform == 'ios' &&
            !const {'fcm', 'apns'}.contains(normalizedProvider)) ||
        normalizedToken.length < 32 ||
        normalizedToken.length > 4096 ||
        normalizedToken != normalizedToken.trim() ||
        RegExp(r'\s').hasMatch(normalizedToken)) {
      throw ArgumentError('Invalid push device registration.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/me/push-devices'),
      body: {
        'platform': normalizedPlatform,
        'provider': normalizedProvider,
        'token': normalizedToken,
      },
    );
  }

  Future<Map<String, dynamic>> listPushDevices() =>
      _request('GET', baseUri.resolve('/api/me/push-devices'));

  Future<Map<String, dynamic>> revokePushDevice(String deviceId) {
    final normalizedId = deviceId.trim().toLowerCase();
    if (!_isCanonicalAccountId(normalizedId)) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Invalid push device UUID');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/me/push-devices/$normalizedId'),
    );
  }

  Future<Map<String, dynamic>> listNotifications({
    int limit = 30,
    String? cursor,
    String category = 'all',
    bool unreadOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/social/notifications')
          .replace(queryParameters: {
            'limit': '$limit',
            'category': category,
            'unread_only': '$unreadOnly',
            if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          }));

  /// Opens the authenticated Backend notification stream. The Backend
  /// reads the canonical notification inbox from its own PostgreSQL database;
  /// the client never calls internal services directly. Reconnect with the returned stream_cursor.
  Stream<Map<String, dynamic>> streamNotifications({String? lastEventId}) async* {
    Future<http.StreamedResponse> sendStream() async {
      final request = http.Request(
        'GET',
        baseUri.resolve('/api/social/notifications/stream'),
      );
      request.headers.addAll(await _headers());
      request.headers['Accept'] = 'text/event-stream';
      if (lastEventId != null && lastEventId.isNotEmpty) {
        request.headers['Last-Event-ID'] = lastEventId;
      }
      return _client.send(request).timeout(const Duration(seconds: 120));
    }
    var response = await sendStream();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '') ??
          (2 << retryIndex);
      if (retryAfter > 30) break;
      await response.stream.drain<void>();
      if (retryAfter > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfter));
      }
      response = await sendStream();
    }
    if (response.statusCode != 200 ||
        !(response.headers['content-type'] ?? '').toLowerCase().startsWith('text/event-stream')) {
      _decodeObject(await http.Response.fromStream(response));
      throw BackendApiException(
        'The notification stream returned an invalid response.',
        statusCode: response.statusCode,
      );
    }

    var buffer = '';
    String? eventId;
    String? eventType;
    final dataLines = <String>[];

    Map<String, dynamic>? dispatch() {
      if (dataLines.isEmpty || eventType != null && eventType != 'notification') {
        dataLines.clear();
        eventType = null;
        return null;
      }
      final decoded = jsonDecode(dataLines.join('\n'));
      dataLines.clear();
      eventType = null;
      if (decoded is! Map) {
        throw const FormatException('Notification stream event must be a JSON object.');
      }
      return <String, dynamic>{
        ...Map<String, dynamic>.from(decoded),
        if (eventId != null) 'stream_cursor': eventId,
      };
    }

    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        final newline = buffer.indexOf('\n');
        if (newline < 0) break;
        var line = buffer.substring(0, newline);
        buffer = buffer.substring(newline + 1);
        if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
        if (line.isEmpty) {
          final item = dispatch();
          if (item != null) yield item;
        } else if (line.startsWith(':')) {
          continue;
        } else if (line.startsWith('id:')) {
          eventId = line.substring(3).trimLeft();
        } else if (line.startsWith('event:')) {
          eventType = line.substring(6).trimLeft();
        } else if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trimLeft());
        }
      }
    }
    if (buffer.isNotEmpty) {
      var line = buffer;
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.startsWith('data:')) dataLines.add(line.substring(5).trimLeft());
      if (line.startsWith('id:')) eventId = line.substring(3).trimLeft();
      if (line.startsWith('event:')) eventType = line.substring(6).trimLeft();
    }
    final finalItem = dispatch();
    if (finalItem != null) yield finalItem;
  }

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request('POST', baseUri.resolve('/api/notifications/read'),
          body: {'notificationId': notificationId});

  /// Reads a member-owned Testagram profile from Main's canonical member API.
  /// Main applies block, privacy and connected-Blogger ownership rules.
  Future<Map<String, dynamic>> getProfile(String userId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members').replace(queryParameters: {'userId': userId}),
    );
    final raw = response['member'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid member profile.');
    }
    final profile = Map<String, dynamic>.from(raw);
    final privateAccount = profile['is_private'] == true || profile['is_private'] == 1;
    final following = profile['is_following'] == true || profile['is_following'] == 1;
    final pending = profile['request_pending'] == true || profile['request_pending'] == 1;
    profile
      ..['is_private'] = privateAccount
      ..['is_following'] = following
      ..['request_pending'] = pending
      ..['protected_account'] = privateAccount
      ..['can_view_posts'] = !privateAccount || following
      ..['is_self'] = false
      ..['followers_count'] = profile['followers'] ?? 0
      ..['following_count'] = profile['following'] ?? 0
      ..['follow_status'] = pending ? 'pending' : (following ? 'following' : 'none')
      ..['is_verified'] = (profile['verified_at'] ?? '').toString().isNotEmpty;

    var links = <Map<String, dynamic>>[];
    try {
      final linksResponse = await _request(
        'GET',
        baseUri.resolve('/api/profile/links').replace(queryParameters: {'userId': userId}),
      );
      final rawLinks = linksResponse['links'];
      links = rawLinks is List
          ? rawLinks.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
    } on BackendApiException {
      // A private profile may correctly hide its custom links from this viewer.
    }
    profile['profile_links'] = links;
    final savedSocialLinks = profile['social_links'] is Map
        ? Map<String, dynamic>.from(profile['social_links'] as Map)
        : <String, dynamic>{};
    profile['social_links'] = {
      ...savedSocialLinks,
      for (final link in links)
        (link['label'] ?? '').toString(): (link['url'] ?? '').toString(),
    };
    return {'data': profile};
  }

  /// Resolves the signed-in member through Main's session endpoint, then loads
  /// the same canonical profile DTO used for every other member.
  Future<Map<String, dynamic>> getMyProfile() async {
    final session = await _request('GET', baseUri.resolve('/api/me'));
    final user = session['user'];
    if (user is! Map || (user['id'] ?? '').toString().isEmpty) {
      throw const BackendApiException('Sign in to load your Testagram profile.');
    }
    final response = await getProfile(user['id'].toString());
    final canonical = Map<String, dynamic>.from(response['data'] as Map);
    final profile = canonical
      ..['is_self'] = true
      ..['can_view_posts'] = true
      ..['protected_account'] = false
      ..['display_name'] = profileNameFallback(canonical).isNotEmpty
          ? profileNameFallback(canonical)
          : (user['displayName'] ?? '')
      // Main's member DTO already prefers the member-owned Blogger avatar.
      // Never overwrite it with the Google provider fallback from /api/me.
      ..['avatar_url'] = canonical['avatar_url'] ?? user['avatarUrl'];
    return {'data': profile};
  }

  String profileNameFallback(dynamic profile) =>
      profile is Map ? (profile['display_name'] ?? '').toString() : '';

  /// Resolves a public Testagram handle through the authenticated Backend.
  /// The Backend applies discoverability, protected-account and block rules.
  Future<Map<String, dynamic>> resolveProfileUsername(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (!RegExp(r'^[A-Za-z0-9_.]{2,30}$').hasMatch(normalized)) {
      throw ArgumentError.value(username, 'username', 'Enter a valid Testagram username');
    }
    return callCapability('testagram.social.profile.resolve', input: {'username': normalized});
  }
  /// Updates the authenticated member's profile through Main's canonical
  /// profile-link route. Avatar and cover IDs must reference verified media
  /// already owned by this member in one of their connected Blogger blogs.
  Future<Map<String, dynamic>> updateMemberProfile({
    required String username,
    required String displayName,
    required String bio,
    required String website,
    required String location,
    String bloggerProfileUrl = '',
    String? avatarMediaAssetId,
    String? coverMediaAssetId,
    bool clearAvatar = false,
    bool clearCover = false,
    Map<String, String> socialLinks = const {},
    String headline = '',
    String pronouns = '',
    String profileCategory = '',
    Map<String, String> profileFields = const {},
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/profiles/link'),
        body: {
          'username': username,
          'displayName': displayName,
          'bloggerProfileUrl': bloggerProfileUrl,
          'bio': bio,
          'website': website,
          'location': location,
          'headline': headline,
          'pronouns': pronouns,
          'profileCategory': profileCategory,
          'profileFields': profileFields,
          'socialLinks': socialLinks,
          if (avatarMediaAssetId != null && avatarMediaAssetId.isNotEmpty)
            'avatarMediaAssetId': avatarMediaAssetId,
          if (coverMediaAssetId != null && coverMediaAssetId.isNotEmpty)
            'coverMediaAssetId': coverMediaAssetId,
          if (clearAvatar) 'clearAvatar': true,
          if (clearCover) 'clearCover': true,
        },
      );

  /// Lists only ready, verified images from the signed-in member's connected
  /// Blogger libraries. No local or third-party URL can be attached as profile media.
  Future<Map<String, dynamic>> getOwnedBloggerMedia({String? blogId}) =>
      _request(
        'GET',
        baseUri.resolve('/api/media').replace(queryParameters: {
          if (blogId != null && blogId.isNotEmpty) 'blogId': blogId,
        }),
      );

  Future<Map<String, dynamic>> updateProfileLinks(
    List<Map<String, String>> links,
  ) {
    if (links.length > 5) {
      throw ArgumentError.value(links.length, 'links', 'At most five profile links are allowed');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/profile/links'),
      body: {'links': links},
    );
  }

  /// Loads the privacy-filtered Blogger/native/public-video timeline from Main.
  /// Main currently uses bounded offset pagination; this adapter exposes the
  /// cursor shape expected by the Flutter profile UI without inventing a second API.
  Future<Map<String, dynamic>> getProfilePosts(
    String userId, {
    int limit = 20,
    String? cursor,
    bool mediaOnly = false,
  }) async {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/posts').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rawPosts = response['posts'];
    final rows = rawPosts is List
        ? rawPosts.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
        : <Map<String, dynamic>>[];
    final mapped = rows.map((post) {
      final html = (post['html'] ?? '').toString();
      final content = html
          .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final image = (post['image'] ?? '').toString();
      final video = (post['video'] ?? '').toString();
      return <String, dynamic>{
        ...post,
        'content': content.isNotEmpty ? content : (post['title'] ?? '').toString(),
        'image_url': image,
        'is_video': video.isNotEmpty,
        'media_urls': [
          if (image.isNotEmpty) {'url': image},
          if (video.isNotEmpty) {'url': video},
        ],
        'likes_count': post['likes_count'] ?? 0,
        'replies_count': post['replies_count'] ?? 0,
      };
    }).toList();
    final visible = mediaOnly
        ? mapped.where((post) =>
            (post['image_url'] ?? '').toString().isNotEmpty ||
            post['is_video'] == true).toList()
        : mapped;
    final hasMore = response['hasMore'] == true;
    final nextOffset = offset + rows.length;
    return {
      'data': {
        'posts': visible,
        'has_more': hasMore,
        'next_cursor': hasMore ? '$nextOffset' : '',
      },
    };
  }

  /// Loads replies or reposts authored by a member from Main's unified activity API.
  Future<Map<String, dynamic>> getProfileActivity(
    String userId, {
    required String kind,
    int limit = 20,
    int offset = 0,
  }) async {
    if (!const {'replies', 'reposts'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected replies or reposts');
    }
    if (limit < 1 || limit > 40 || offset < 0 || offset > 10000) {
      throw ArgumentError('Profile activity pagination is invalid');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/activity').replace(queryParameters: {
        'userId': userId,
        'kind': kind,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['activity'] is List
        ? (response['activity'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    return {
      'data': {
        'activity': rows,
        'has_more': response['hasMore'] == true,
        'next_offset': offset + rows.length,
      },
    };
  }

  /// Main returns up to 100 privacy-filtered connections per request.
  Future<Map<String, dynamic>> listProfileConnections(
    String userId, {
    required String kind,
    int limit = 30,
    String? cursor,
  }) async {
    if (!const {'followers', 'following'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected followers or following');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    if (offset < 0 || offset > 10000) {
      throw ArgumentError.value(cursor, 'cursor', 'Offset must be between 0 and 10000');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/$kind').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['members'] is List
        ? (response['members'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    final next = offset + rows.length;
    final hasMore = response['hasMore'] == true;
    return {
      'data': {
        'items': rows,
        'next_cursor': hasMore ? '$next' : '',
        'has_more': hasMore && next > offset,
      },
    };
  }

  Future<Map<String, dynamic>> getFollowState(String targetUserId) async {
    final response = await getProfile(targetUserId);
    final profile = response['data'] as Map;
    return {
      'following': profile['is_following'] == true || profile['is_following'] == 1,
      'pending': profile['follow_status'] == 'pending',
    };
  }

  Future<Map<String, dynamic>> followUser(String targetUserId) =>
      _request('POST', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});

  Future<Map<String, dynamic>> unfollowUser(String targetUserId) =>
      _request('DELETE', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});
  // Keep the client-side UUID rules identical to Backend socialUUIDPattern.
  // The Backend accepts RFC UUID versions 1-8 and the RFC variant bits only.
  bool _isCanonicalAccountId(String id) {
    if (id.length != 36) return false;
    final version = id.codeUnitAt(14);
    final variant = id.codeUnitAt(19);
    if (version < 49 || version > 56) return false;
    if (variant != 56 && variant != 57 && variant != 97 && variant != 98) return false;
    for (var index = 0; index < id.length; index++) {
      if (const {8, 13, 18, 23}.contains(index)) {
        if (id[index] != '-') return false;
        continue;
      }
      final code = id.codeUnitAt(index);
      final isDigit = code >= 48 && code <= 57;
      final isLowerHex = code >= 97 && code <= 102;
      if (!isDigit && !isLowerHex) return false;
      if (index == 14 && !'12345678'.contains(id[index])) return false;
      if (index == 19 && !'89ab'.contains(id[index])) return false;
    }
    return true;
  }
  /// Blocks a Testagram account. The Backend removes both directions of follow.
  Future<Map<String, dynamic>> blockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('POST', baseUri.resolve('/api/blocks'),
        body: {'userId': id});
  }

  /// Removes only the caller's block; previous follows are not restored.
  Future<Map<String, dynamic>> unblockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/blocks'),
        body: {'userId': id}, includeDeleteBody: true);
  }

  /// Reads the canonical federation preference through the public Backend API.
  /// The Testagram native access token is attached by the shared authenticated request path.
  Future<Map<String, dynamic>> getMyFederationPreference() =>
      _request('GET', baseUri.resolve('/api/me/federation'));

  /// Updates federation opt-in. Backend remains authoritative for account
  /// status, discoverability, privacy and rollout eligibility.
  Future<Map<String, dynamic>> updateMyFederationPreference({required bool enabled}) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/federation'),
        body: {'enabled': enabled},
      );

  /// Reads explicit opt-in settings for Testagram social activity emails.
  Future<Map<String, dynamic>> getMyEmailNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/email-notifications'));

  /// Saves granular consent for new-follower and new-post email notifications.
  Future<Map<String, dynamic>> updateMyEmailNotificationPreferences({
    required bool newFollowerEmailEnabled,
    required bool newPostEmailEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/email-notifications'),
        body: {
          'new_follower_email_enabled': newFollowerEmailEnabled,
          'new_post_email_enabled': newPostEmailEnabled,
        },
      );

  /// Lists remote ActivityPub and Bluesky authors followed by this native
  /// Testagram account. Remote identities remain distinct from local accounts.
  Future<Map<String, dynamic>> listRemoteAuthorSubscriptions() =>
      _request('GET', baseUri.resolve('/api/federation/subscriptions'));

  /// Subscribes to a canonical ActivityPub actor URI or Bluesky DID.
  /// The Backend/Federation services verify the identity before it is feed-eligible.
  Future<Map<String, dynamic>> subscribeRemoteAuthor({
    required String protocol,
    required String identity,
    String handle = '',
  }) {
    final normalizedProtocol = protocol.trim().toLowerCase();
    final normalizedIdentity = identity.trim();
    final normalizedHandle = handle.trim();
    if (normalizedProtocol == 'activitypub') {
      final uri = Uri.tryParse(normalizedIdentity);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
          uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
          normalizedIdentity.length > 2048) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical HTTPS ActivityPub actor URI');
      }
    } else if (normalizedProtocol == 'bluesky') {
      if (!RegExp(r'^did:(plc:[a-z2-7]{24}|web:[^\s/?#@]+)$').hasMatch(normalizedIdentity) ||
          normalizedIdentity.length > 512) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical Bluesky DID');
      }
    } else {
      throw ArgumentError.value(protocol, 'protocol', 'Protocol must be activitypub or bluesky');
    }
    if (normalizedHandle.length > 256) {
      throw ArgumentError.value(handle, 'handle', 'Remote display handle is too long');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/federation/subscriptions'),
      body: {
        'protocol': normalizedProtocol,
        'identity': normalizedIdentity,
        if (normalizedHandle.isNotEmpty) 'handle': normalizedHandle,
      },
    );
  }

  /// Removes only this user's remote-author subscription.
  Future<Map<String, dynamic>> unsubscribeRemoteAuthor(String subscriptionId) {
    final id = subscriptionId.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(id)) {
      throw ArgumentError.value(subscriptionId, 'subscriptionId', 'Invalid subscription UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/federation/subscriptions/$id'));
  }

  /// Reads the authenticated user's wallet from the native Backend ledger.
  Future<Map<String, dynamic>> getWalletBalance({String currency = 'KES'}) =>
      callCapability('testagram.wallet.balance', input: {'currency': currency});

  /// Lists the authenticated user's wallet transactions (Backend maximum: 100).
  Future<Map<String, dynamic>> listWalletTransactions({int limit = 50}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    return callCapability('testagram.wallet.transactions.list', input: {'limit': limit});
  }

  /// Resolves a recipient username before the user confirms a transfer.
  Future<Map<String, dynamic>> resolveWalletRecipient(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (normalized.length < 2 || normalized.length > 30) {
      throw ArgumentError.value(username, 'username', 'Enter a valid recipient username');
    }
    return callCapability('testagram.wallet.recipient.resolve', input: {'username': normalized});
  }

  /// Transfers funds using a client-generated idempotency key.
  Future<Map<String, dynamic>> transferWalletFunds({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty || normalizedAmount == null ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.transfer', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note,
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Looks up a previously submitted transfer by its sender-scoped idempotency key.
  /// This is read-only and is used to reconcile a lost response after app restart.
  Future<Map<String, dynamic>> getWalletTransferStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability(
      'testagram.wallet.transfer.status',
      input: {'idempotency_key': key},
    );
  }

  /// Sends a creator tip from the authenticated user's KES wallet.
  /// The Backend records it as a distinct, idempotent ledger transfer.
  Future<Map<String, dynamic>> tipWalletCreator({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty ||
        normalizedAmount == null ||
        idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.tip', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Starts a KES-only M-Pesa STK Push. Settlement is confirmed asynchronously
  /// by the signed provider callback; a successful request is not a credit.
  Future<Map<String, dynamic>> requestMpesaTopUp({
    required String phone,
    required int amountKes,
    required String idempotencyKey,
  }) {
    if (amountKes < 10 || amountKes > 150000 ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128) {
      throw ArgumentError('Amount or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.mpesa.stk_push', input: {
      'phone': phone.trim(),
      'amount_kes': amountKes,
      'currency': 'KES',
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Reads the server-side settlement state for an M-Pesa checkout request.
  Future<Map<String, dynamic>> getMpesaTopUpStatus(String checkoutRequestId) {
    if (checkoutRequestId.trim().isEmpty || checkoutRequestId.length > 128) {
      throw ArgumentError.value(checkoutRequestId, 'checkoutRequestId');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {
      'checkout_request_id': checkoutRequestId.trim(),
    });
  }

  /// Recovers an ambiguous M-Pesa attempt by its owner-scoped idempotency key.
  Future<Map<String, dynamic>> getMpesaTopUpAttemptStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {'idempotency_key': key});
  }
  /// Native Backend conversation list. Only active memberships are returned.
  Future<Map<String, dynamic>> listConversations({int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return callCapability('testagram.conversations.list', input: {'limit': limit});
  }

  /// Creates or reuses a one-to-one conversation. Group creation remains
  /// disabled until the Backend exposes explicit invitation acceptance.
  Future<Map<String, dynamic>> createConversation(List<String> memberIds, {String title = ''}) {
    if (memberIds.length != 1) {
      throw ArgumentError.value(memberIds, 'memberIds', 'Provide exactly one recipient');
    }
    return callCapability('testagram.conversations.create', input: {
      'member_ids': memberIds,
      if (title.trim().isNotEmpty) 'title': title.trim(),
    });
  }

  /// Lists encrypted message envelopes for an active conversation membership.
  Future<Map<String, dynamic>> listMessages(String conversationId, {int limit = 50, String? cursor}) {
    if (conversationId.trim().isEmpty || limit < 1 || limit > 100) {
      throw ArgumentError('Conversation ID or message limit is invalid');
    }
    return callCapability('testagram.messages.list', input: {
      'conversation_id': conversationId.trim(),
      'limit': limit,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    });
  }

  /// Writes a message only after the caller has encrypted it locally.
  /// This method accepts ciphertext and never accepts plaintext body text.
  Future<Map<String, dynamic>> sendEncryptedMessage({
    required String conversationId,
    required String ciphertext,
    required String nonce,
    required String clientMessageId,
    required int epoch,
    String aad = '',
  }) {
    if (conversationId.trim().isEmpty || ciphertext.isEmpty || nonce.isEmpty ||
        clientMessageId.trim().isEmpty || epoch < 1) {
      throw ArgumentError('Encrypted message envelope is incomplete');
    }
    return callCapability('testagram.messages.send_encrypted', input: {
      'conversation_id': conversationId.trim(),
      'ciphertext': ciphertext,
      'nonce': nonce,
      'client_message_id': clientMessageId.trim(),
      'e2ee_epoch': epoch,
      'aad': aad,
    });
  }

  Future<Map<String, dynamic>> deleteMessage(String messageId) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.delete', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> reactToMessage({
    required String messageId,
    String reaction = '❤️',
    bool remove = false,
  }) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    final emoji = reaction.trim();
    if (emoji.isEmpty || emoji.length > 32) throw ArgumentError.value(reaction, 'reaction');
    return callCapability('testagram.messages.react', input: {
      'message_id': messageId.trim(),
      'reaction': emoji,
      'remove': remove,
    });
  }
  Future<Map<String, dynamic>> markMessageRead(String messageId) {
    if (messageId.trim().isEmpty) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.mark_read', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> listConversationCalls(String conversationId) {
    if (conversationId.trim().isEmpty) throw ArgumentError.value(conversationId, 'conversationId');
    return callCapability('testagram.calls.list', input: {'conversation_id': conversationId.trim()});
  }

  Future<Map<String, dynamic>> getCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.get', input: {'call_id': callId.trim()});
  }

  /// Creates a one-to-one P2P session and returns scoped signaling and TURN credentials.
  /// A ringing session is not connected media until WebRTC reaches a connected state.
  Future<Map<String, dynamic>> createCallSession(String conversationId, {String kind = 'video'}) {
    if (conversationId.trim().isEmpty || !const {'voice', 'video'}.contains(kind)) {
      throw ArgumentError('Call session parameters are invalid');
    }
    return callCapability('testagram.calls.create', input: {
      'conversation_id': conversationId.trim(),
      'kind': kind,
    });
  }

  Future<Map<String, dynamic>> joinCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.join', input: {'call_id': callId.trim()});
  }

  /// Renews the short-lived signaling ticket for an active call participant.
  /// The Backend rechecks call membership and issues fresh TURN credentials.
  Future<Map<String, dynamic>> getCallMediaToken(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.media.token', input: {'call_id': callId.trim()});
  }

  Future<Map<String, dynamic>> endCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.end', input: {'call_id': callId.trim()});
  }

  /// Lists live Audio Spaces using the canonical Backend authorization boundary.
  Future<Map<String, dynamic>> listLiveAudioSpaces() =>
      callCapability('testagram.audio_spaces.list_live');

  Future<Map<String, dynamic>> getAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.get', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> getMyAudioSpaceStatus(String spaceId) =>
      callCapability('testagram.audio_spaces.my_status', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> createAudioSpace({
    required String title,
    String description = '',
    int maxAudience = 1000,
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000 ||
        maxAudience < 2 || maxAudience > 10000) {
      throw ArgumentError('Audio Space title, description or audience limit is invalid');
    }
    return callCapability('testagram.audio_spaces.create', input: {
      'title': name,
      'description': description.trim(),
      'max_audience': maxAudience,
    });
  }

  Future<Map<String, dynamic>> joinAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.join', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> leaveAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.leave', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> requestAudioSpaceSpeaker(String spaceId) =>
      callCapability('testagram.audio_spaces.request_speaker', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> listAudioSpaceSpeakerRequests(String spaceId) =>
      callCapability('testagram.audio_spaces.pending_speaker_requests', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> decideAudioSpaceSpeaker({
    required String spaceId,
    required String userId,
    required bool approve,
  }) {
    if (userId.trim().isEmpty || userId.length > 64) {
      throw ArgumentError.value(userId, 'userId');
    }
    return callCapability('testagram.audio_spaces.decide_speaker', input: {
      'space_id': _requiredSpaceId(spaceId),
      'user_id': userId.trim(),
      'decision': approve ? 'approved' : 'denied',
    });
  }

  Future<Map<String, dynamic>> updateAudioSpace({
    required String spaceId,
    required String title,
    String description = '',
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000) {
      throw ArgumentError('Audio Space update is invalid');
    }
    return callCapability('testagram.audio_spaces.update', input: {
      'space_id': _requiredSpaceId(spaceId),
      'title': name,
      'description': description.trim(),
    });
  }

  Future<Map<String, dynamic>> endAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.end', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> sendAudioSpaceSuperchat({
    required String spaceId,
    required String message,
    required String amount,
    required String idempotencyKey,
  }) {
    if (message.trim().isEmpty || utf8.encode(message.trim()).length > 280 ||
        amount.trim().isEmpty || idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128) {
      throw ArgumentError('Audio Space Super Chat details are invalid');
    }
    return callCapability('testagram.audio_spaces.superchat', input: {
      'space_id': _requiredSpaceId(spaceId),
      'message': message.trim(),
      'amount': amount.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  String _requiredSpaceId(String value) {
    final id = value.trim();
    if (id.isEmpty || id.length > 64) throw ArgumentError.value(value, 'spaceId');
    return id;
  }

  /// Follow-request moderation uses Main's canonical follow-request handlers.
  Future<Map<String, dynamic>> listFollowRequests() async {
    final response = await _request('GET', baseUri.resolve('/api/follow-requests'));
    final rows = response['requests'] is List
        ? (response['requests'] as List).whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'user_id': row['requester_id'] ?? row['user_id']};
          }).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': rows}};
  }

  Future<Map<String, dynamic>> acceptFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'accept'});
  }

  Future<Map<String, dynamic>> rejectFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'reject'});
  }

  Future<Map<String, dynamic>> getPostPoll(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/poll'));
  }

  Future<Map<String, dynamic>> getPostReactionState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reaction'));
  }

  Future<Map<String, dynamic>> getPostRepostState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reposts'));
  }

  Future<Map<String, dynamic>> getPublicFeed({int limit = 20, String? before}) {
    if (limit < 1 || limit > 50) throw ArgumentError.value(limit, 'limit');
    final query = <String, String>{'limit': '$limit'};
    if (before != null && before.trim().isNotEmpty) query['before'] = before.trim();
    return _request('GET', baseUri.resolve('/api/feed/public').replace(queryParameters: query));
  }

  String _requiredThreadId(String value) {
    final id = value.trim();
    if (!_isCanonicalAccountId(id.toLowerCase())) {
      throw ArgumentError.value(value, 'threadId', 'Invalid Testagram thread UUID');
    }
    return id.toLowerCase();
  }

  Future<Map<String, dynamic>> getThread(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> deleteThread(String threadId) =>
      _request('DELETE', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> listThreadLikes(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadLikeState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes/state'));

  Future<Map<String, dynamic>> listThreadReposts(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadRepostState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts/state'));

  Future<Map<String, dynamic>> getThreadLikeStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/likes/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadRepostStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/reposts/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadBookmarkStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/bookmarks/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getBrowsingHistory() =>
      _request('GET', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> recordBrowsingHistory({
    required String entityType,
    required String entityId,
    Map<String, dynamic> metadata = const {},
  }) {
    if (!const {'post', 'thread', 'video'}.contains(entityType.trim().toLowerCase()) ||
        entityId.trim().isEmpty || entityId.length > 64) {
      throw ArgumentError('Browsing history item is invalid');
    }
    return _request('POST', baseUri.resolve('/api/social/history'), body: {
      'entity_type': entityType.trim().toLowerCase(),
      'entity_id': entityId.trim(),
      'metadata': metadata,
    });
  }

  Future<Map<String, dynamic>> clearBrowsingHistory() =>
      _request('DELETE', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> listOwnedMedia() =>
      _request('POST', baseUri.resolve('/api/media/list'), body: const {});

  Future<Map<String, dynamic>> getPrivateMediaDownloadUrl(String key) {
    if (key.trim().isEmpty || key.length > 1024) throw ArgumentError.value(key, 'key');
    return _request('POST', baseUri.resolve('/api/media/private-download-url'),
        body: {'key': key.trim()});
  }

  /// Calls a first-party Backend capability. Product data never bypasses
  /// the Backend and the Testagram native access token is attached by the shared request path.
  Future<List<Map<String, dynamic>>> getCreatorVideoChannels() async {
    final result = await _request('GET', baseUri.resolve('/api/video/channels'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator channel list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> getPublicVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/video/channels/$id'),
      authenticated: false,
    );
  }

  Future<Map<String, dynamic>> subscribeToCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<Map<String, dynamic>> unsubscribeFromCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<List<Map<String, dynamic>>> getCreatorVideos() async {
    final result = await _request('GET', baseUri.resolve('/api/video/uploads'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator video list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> createCreatorVideoChannel({
    required String handle,
    required String name,
    String description = '',
  }) {
    final normalizedHandle = handle.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final normalizedName = name.trim();
    final validHandle = normalizedHandle.length >= 3 && normalizedHandle.length <= 40 &&
        normalizedHandle.split('').every((character) => RegExp(r'[a-z0-9._-]').hasMatch(character));
    if (!validHandle || normalizedName.isEmpty || normalizedName.length > 120 || description.length > 2000) {
      throw ArgumentError('Enter a valid channel handle, name and description.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels'),
      body: {
        'handle': normalizedHandle,
        'name': normalizedName,
        'description': description.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> uploadCreatorVideo({
    required String filePath,
    required String channelId,
    required String title,
    String description = '',
  }) async {
    final normalizedTitle = title.trim();
    final filename = filePath.split('/').last;
    final extension = filename.contains('.') ? filename.substring(filename.lastIndexOf('.')).toLowerCase() : '';
    if (filePath.trim().isEmpty || channelId.trim().isEmpty || normalizedTitle.isEmpty ||
        normalizedTitle.length > 200 || description.length > 4000 ||
        !const {'.mp4', '.mov', '.mkv', '.webm'}.contains(extension)) {
      throw ArgumentError('Choose a valid MP4, MOV, MKV or WebM video and enter its title.');
    }
    Future<http.Response> send({bool forceRefresh = false}) async {
      final request = http.MultipartRequest('POST', baseUri.resolve('/api/video/uploads'))
        ..headers.addAll(await _headers(forceRefresh: forceRefresh))
        ..fields['channel_id'] = channelId
        ..fields['title'] = normalizedTitle
        ..fields['description'] = description.trim()
        ..fields['visibility'] = 'private'
        ..files.add(await http.MultipartFile.fromPath('video', filePath));
      final streamed = await _client.send(request).timeout(const Duration(hours: 2));
      return http.Response.fromStream(streamed);
    }
    http.Response response;
    try {
      response = await send();
      if (response.statusCode == 401) response = await send(forceRefresh: true);
    } on TimeoutException {
      throw const BackendApiException('Upload status is unknown after the connection timed out. Do not retry the same file until the upload has been checked.');
    } on http.ClientException {
      throw const BackendApiException('The upload connection was interrupted. Its final status is unknown; do not retry the same file until it has been checked.');
    }
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> getCreatorVideoStatus(String videoId) {
    return _request('GET', baseUri.resolve('/api/video/uploads/$videoId'));
  }

  Future<Map<String, dynamic>> publishCreatorVideo(String videoId) {
    return _request('POST', baseUri.resolve('/api/video/uploads/$videoId/publish'));
  }

  Future<void> deleteCreatorVideo(String videoId) async {
    final id = videoId.trim();
    final parts = id.split('-');
    final validId = parts.length == 5 &&
        parts[0].length == 8 &&
        parts[1].length == 4 &&
        parts[2].length == 4 &&
        parts[3].length == 4 &&
        parts[4].length == 12 &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(parts.join());
    if (!validId) {
      throw ArgumentError.value(videoId, 'videoId', 'A valid video ID is required.');
    }
    await _request('DELETE', baseUri.resolve('/api/video/uploads/$id'));
  }

  Future<List<String>> getCreatorVideoChannelSubscriptions() async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/video/subscriptions'),
    );
    final items = response['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => (item['channel_id'] ?? '').toString())
        .where((id) => _isCanonicalAccountId(id))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> getVideoFeed() async {
    // The TV feed is public. Do not make anonymous viewing depend on a
    // native account token; the Backend enforces visibility on the feed.
    final response = await _retrySafeReadDuringWake(() => _client.get(
      baseUri.resolve('/api/video/feed'),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 120)));
    return _decodeList(response);
  }

  Uri videoManifestUri(String videoId) =>
      baseUri.resolve('/api/video/uploads/$videoId/manifest');

  // Manifest and HLS segment access is authorized by the short-lived,
  // video-scoped playback token in the Backend redirect, not account identity.
  Future<Map<String, String>> videoPlaybackHeaders() async => const {};

  Future<void> recordVideoView(String videoId, String session) async {
    if (session.length < 8 ||
        session.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(session)) {
      throw ArgumentError.value(session, 'session', 'Invalid playback session identifier');
    }
    final response = await _client.post(
      baseUri.resolve('/api/video/uploads/$videoId/view'),
      headers: {
        'Accept': 'application/json',
        'X-Playback-Session': session,
      },
    ).timeout(const Duration(seconds: 120));
    _decodeObject(response);
  }
  Future<bool> likeVideo(String videoId) async {
    final result = await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/like'));
    return result['liked'] == true;
  }

  Future<List<Map<String, dynamic>>> getVideoComments(String videoId) =>
      _requestList(baseUri.resolve('/api/video/uploads/$videoId/comments'));

  Future<void> addVideoComment(String videoId, String body) async {
    final value = body.trim();
    if (value.isEmpty || value.length > 4000) {
      throw const BackendApiException('Comments must contain 1–4000 characters.');
    }
    await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/comments'),
        body: {'body': value});
  }

  Future<List<Map<String, dynamic>>> _requestList(Uri uri) async {
    Future<http.Response> send({bool forceRefresh = false}) async =>
        _client.get(uri, headers: await _headers(forceRefresh: forceRefresh))
            .timeout(const Duration(seconds: 120));
    var forceRefresh = false;
    var response = await send();
    if (response.statusCode == 401) {
      forceRefresh = true;
      response = await send(forceRefresh: true);
    }
    response = await _retrySafeReadDuringWake(
      () => send(forceRefresh: forceRefresh),
      initialResponse: response,
    );
    return _decodeList(response);
  }

  // All read-only API surfaces share the same bounded recovery behavior.
  // The edge has already attempted the provider wake; these retries allow a
  // slow application/database cold start to finish without replaying writes.
  Future<http.Response> _retrySafeReadDuringWake(
    Future<http.Response> Function() send, {
    http.Response? initialResponse,
  }) async {
    var response = initialResponse ?? await send();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfterSeconds =
          _retryAfterSeconds(response) ?? (2 << retryIndex);
      if (retryAfterSeconds > 30) break;
      if (retryAfterSeconds > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
      }
      response = await send();
    }
    return response;
  }

  List<Map<String, dynamic>> _decodeList(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid list response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['message'] ?? decoded['error'] ?? 'Video request failed').toString()
          : ['Video request failed (', response.statusCode, ').'].join();
      throw BackendApiException(message, statusCode: response.statusCode);
    }
    if (decoded is! List) {
      throw const BackendApiException('The server returned an invalid list response.');
    }
    return decoded.whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<Map<String, dynamic>> callCapability(
    String capability, {
    Map<String, dynamic> input = const {},
  }) {
    if (capability.trim().isEmpty || capability.length > 128) {
      throw ArgumentError.value(capability, 'capability', 'Invalid capability name');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/capability'),
      body: {'capability': capability, 'input': input},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    Map<String, String> extraHeaders = const {},
    bool authenticated = true,
    bool includeDeleteBody = false,
    void Function(int statusCode)? onResponseStatus,
  }) async {
    Future<http.Response> send(
      Map<String, String> headers, {
      Duration timeout = const Duration(seconds: 120),
    }) async {
      try {
        // InstaBox can hold the first public-port request while an idle-paused
        // machine resumes and the app listener becomes ready. Its documented
        // cold-start window can exceed the old 20-second client timeout.
        switch (method) {
          case 'GET':
            return await _client.get(uri, headers: headers).timeout(timeout);
          case 'POST':
            return await _client.post(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'PUT':
            return await _client.put(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'DELETE':
            return await _client.delete(uri, headers: headers,
              body: includeDeleteBody ? jsonEncode(body ?? {}) : null).timeout(timeout);
          default:
            throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');
        }
      } on TimeoutException {
        throw const BackendApiException(
          'The request timed out. Check your connection and try again.',
        );
      } on http.ClientException {
        throw const BackendApiException(
          'Could not connect to Testagram. Check your connection.',
        );
      }
    }

    Map<String, String> headers = {
      if (authenticated) ...await _headers() else 'Accept': 'application/json',
      ...extraHeaders,
      if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
    };
    var response = await send(headers);

    // Native access tokens are short-lived. Retry exactly once after the
    // shared session manager rotates the refresh token. Backend auth rejects
    // before executing protected handlers, so this retry cannot duplicate a
    // successfully applied product mutation.
    if (authenticated && response.statusCode == 401) {
      headers = {
        ...await _headers(forceRefresh: true),
        ...extraHeaders,
        if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
      };
      response = await send(headers);
    }

    // An idle InstaBox machine is woken by the real request through the
    // Cloudflare gateway. The gateway marks recovery responses explicitly and
    // supplies Retry-After. Retry once only for safe reads or requests carrying
    // an endpoint-supported Idempotency-Key; never duplicate an arbitrary POST.
    final hasIdempotencyKey = headers.entries.any((entry) =>
        entry.key.toLowerCase() == 'idempotency-key' && entry.value.trim().isNotEmpty);
    // Keep mutation replay narrowly scoped. A generic Idempotency-Key never
    // makes an arbitrary write safe to replay at the client or edge.
    final idempotentPostCreate = method == 'POST' &&
        uri.path == '/api/social/posts' &&
        hasIdempotencyKey;
    // These POST capabilities are read-only lookups. The capability endpoint
    // uses POST for transport, but these exact names perform no product writes;
    // replaying the identical body after the edge confirms readiness is safe.
    final safeReadCapability = method == 'POST' &&
        uri.path == '/api/capability' &&
        const {
          'testagram.wallet.transactions.list',
          'testagram.wallet.transfer.status',
          'testagram.wallet.mpesa.status',
          'testagram.wallet.recipient.resolve',
        }.contains(body?['capability']);
    final replaySafe =
        const {'GET', 'HEAD', 'OPTIONS'}.contains(method) ||
        idempotentPostCreate ||
        safeReadCapability;
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'attempted' &&
        replaySafe) {
      // A genuine request is the InstaBox native wake-on-use trigger. Allow a
      // short, bounded cold-start window for safe reads and the one endpoint
      // whose POST contract guarantees idempotent replay. Never loop forever
      // or wait through a provider max-run cooldown.
      for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
        final retryAfterSeconds =
            _retryAfterSeconds(response) ?? (2 << retryIndex);
        if (retryAfterSeconds > 30) break;
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
        if (response.statusCode != 503 ||
            response.headers['x-testagram-recovery'] != 'attempted') {
          break;
        }
      }
    }
    // The edge deliberately does not replay POST capabilities. Once it marks
    // the machine/application ready, retry only the exact read-only capability
    // allowlist above. Never replay STK Push, transfers, or arbitrary writes.
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready' &&
        safeReadCapability) {
      final retryAfterSeconds = _retryAfterSeconds(response) ?? 1;
      if (retryAfterSeconds <= 30) {
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
      }
    }
    onResponseStatus?.call(response.statusCode);
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready') {
      throw const BackendApiException(
        'Testagram is awake and ready. Check whether the action completed before submitting it again.',
        statusCode: 503,
        code: 'API_ORIGIN_RETRY_READY',
        retryAfter: Duration(seconds: 1),
      );
    }
    return _decodeObject(response);
  }

  Future<Map<String, String>> _headers({bool forceRefresh = false}) async {
    final token = await getAccessToken(forceRefresh: forceRefresh);
    if (token == null || token.trim().isEmpty) {
      throw const BackendApiException('Your session has expired. Sign in again.', statusCode: 401);
    }
    return {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  int? _retryAfterSeconds(http.Response response) {
    final value = int.tryParse(response.headers['retry-after']?.trim() ?? '');
    return value != null && value >= 0 ? value : null;
  }

  Map<String, dynamic> _decodeObject(http.Response response) {
    // HTTP 204 is a successful response with no representation. Treat it as
    // an empty object so DELETE endpoints do not fail JSON decoding.
    if (response.statusCode == 204 ||
        (response.statusCode >= 200 && response.statusCode < 300 && response.body.trim().isEmpty)) {
      return <String, dynamic>{};
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = decoded is Map
          ? (decoded['message'] ?? (error is Map ? error['message'] : error))?.toString()
          : null;
      final retryAfterSeconds = _retryAfterSeconds(response);
      final isMachineRecovery = response.statusCode == 503 &&
          response.headers['x-testagram-recovery'] == 'attempted';
      final errorCode = error is Map
          ? error['code']?.toString()
          : isMachineRecovery && error is String
              ? error
              : null;
      final readableMessage = isMachineRecovery
          ? (retryAfterSeconds != null && retryAfterSeconds > 30
              ? 'Testagram is temporarily unavailable. Please try again in $retryAfterSeconds seconds.'
              : 'Testagram is waking up. Please try again shortly.')
          : (message?.isNotEmpty == true ? message! : 'Request failed. Please try again.');
      throw BackendApiException(
        readableMessage,
        statusCode: response.statusCode,
        code: errorCode,
        retryAfter: retryAfterSeconds == null ? null : Duration(seconds: retryAfterSeconds),
      );
    }
    if (decoded is Map<String, dynamic>) return decoded;
    throw const BackendApiException('The server returned an unexpected response.');
  }

  void close() => _client.close();
}

class BackendApiException implements Exception {
  const BackendApiException(this.message, {this.statusCode, this.code, this.retryAfter});
  final String message;
  final int? statusCode;
  /// Stable machine-readable Backend error code, when supplied by the API.
  final String? code;
  /// Server-provided wait before retrying a temporarily unavailable service.
  final Duration? retryAfter;

  @override
  String toString() => message;
}).hasMatch(idempotencyKey)) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey', 'Invalid idempotency key');
    }
    final title = normalizedTitle.startsWith('Quote: ')
        ? normalizedTitle
        : 'Quote: $normalizedTitle';
    return _request(
      'POST',
      baseUri.resolve('/api/posts'),
      body: {
        'blogId': normalizedBlogId,
        'title': title.length > 300 ? title.substring(0, 300) : title,
        'content': normalizedContent,
        'labels': const <String>[],
        'draft': false,
        'quoteOf': normalizedPostKey,
        'quoteOfTitle': normalizedTitle,
        'quoteOfAuthor': normalizedAuthor,
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
  }

  Future<Map<String, dynamic>> getPrepublicationReviewStatus(String reviewId) {
    final id = reviewId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(reviewId, 'reviewId', 'Invalid pre-publication review UUID');
    }
    return _request('GET', baseUri.resolve('/api/social/moderation/reviews/${Uri.encodeComponent(id)}'));
  }

  /// Resolves a canonical Blogger, native Testagram or public-video metadata post
  /// through Main's privacy-filtered detail endpoint.
  Future<Map<String, dynamic>> getPost(String postId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/posts').replace(queryParameters: {'postKey': postId}),
    );
    final raw = response['post'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid post detail response.');
    }
    final post = Map<String, dynamic>.from(raw);
    final html = (post['content'] ?? '').toString();
    final content = html
        .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ').trim();
    return {
      'data': {
        ...post,
        'content': content,
        'image_url': (post['image_url'] ?? '').toString(),
        'profiles': post['profiles'] is Map
            ? Map<String, dynamic>.from(post['profiles'] as Map)
            : <String, dynamic>{},
      },
    };
  }

  /// Main records views against canonical post keys with daily viewer de-duplication.
  Future<Map<String, dynamic>> recordPostView(String postId) =>
      _request('POST', baseUri.resolve('/api/post-views'),
          body: {'postKeys': [postId]});

  Future<Map<String, dynamic>> getPostInteractionSummary(String postId) async {
    final payload = await getFeedEngagement([postId]);
    final rawData = payload['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : payload;
    final rawReactions = data['reactions'];
    final rawReposts = data['reposts'];
    final reaction = rawReactions is Map && rawReactions[postId] is Map
        ? Map<String, dynamic>.from(rawReactions[postId] as Map)
        : <String, dynamic>{};
    final repost = rawReposts is Map && rawReposts[postId] is Map
        ? Map<String, dynamic>.from(rawReposts[postId] as Map)
        : <String, dynamic>{};
    var bookmarked = false;
    try {
      final saved = await _request('GET', baseUri.resolve('/api/bookmarks'));
      final rows = saved['bookmarks'];
      bookmarked = rows is List && rows.any((row) =>
          row is Map && row['post_key']?.toString() == postId);
    } on BackendApiException catch (error) {
      if (error.statusCode != 401 && error.statusCode != 403) rethrow;
    }
    return {
      'data': {
        'likes': reaction['count'] ?? 0,
        'is_liked': reaction['liked'] == true,
        'reposts': repost['count'] ?? 0,
        'is_reposted': repost['reposted'] == true,
        'is_bookmarked': bookmarked,
      },
    };
  }

  Future<Map<String, dynamic>> reactToPost(String postId, {String emoji = '❤️'}) =>
      _socialApi.setPostLiked(postId, liked: true);

  Future<Map<String, dynamic>> removePostReaction(String postId) =>
      _socialApi.setPostLiked(postId, liked: false);

  Future<Map<String, dynamic>> repostPost(String postId, {String quote = ''}) =>
      _socialApi.setPostReposted(postId, reposted: true);

  Future<Map<String, dynamic>> removePostRepost(String postId) =>
      _socialApi.setPostReposted(postId, reposted: false);

  Future<Map<String, dynamic>> bookmarkPost(String postId) =>
      _request('POST', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> removePostBookmark(String postId) =>
      _request('DELETE', baseUri.resolve('/api/bookmarks'), body: {'postKey': postId});

  Future<Map<String, dynamic>> listPostReplies(String postId, {int limit = 50}) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _socialApi.getPostComments(postId);
    final raw = response['comments'];
    final items = raw is List
        ? raw.whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'content': row['body'] ?? row['content'] ?? ''};
          }).take(limit).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': items}};
  }

  Future<Map<String, dynamic>> listPostInteractions(
    String postId, {
    required String kind,
    int limit = 100,
  }) async {
    if (!const {'likes', 'reposts', 'quotes'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Unsupported post interaction kind');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/post-interactions').replace(queryParameters: {
        'postKey': postId,
        'kind': kind,
        'limit': '$limit',
      }),
    );
    return {'data': response};
  }

  Future<Map<String, dynamic>> createPostReply(String postId, String content) =>
      _socialApi.createPostComment(postId, content);

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _socialApi.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      );

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _socialApi.resolvePublicBloggerVideo(postKey);

  /// Reads Testagram engagement for canonical Blogger post URLs as well as native posts.
  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) =>
      _socialApi.getFeedEngagement(postKeys);

  /// Sets a like against the canonical post key used by the unified social feed.
  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _socialApi.setPostLiked(postKey, liked: liked);

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _socialApi.setPostReposted(postKey, reposted: reposted);

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _socialApi.getPostComments(postKey);

  @override
  Future<Map<String, dynamic>> createPostComment(String postKey, String body) =>
      _socialApi.createPostComment(postKey, body);

  /// Returns public hashtag topics ordered by distinct-post volume over seven days.
  Future<Map<String, dynamic>> getTrendingHashtags({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/trending').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Returns globally trending public discussion words from the last seven days.
  Future<Map<String, dynamic>> getTrendingWords({int limit = 20}) {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/trends/words').replace(
        queryParameters: {'limit': '$limit'},
      ),
    );
  }

  /// Loads a privacy-filtered, cursor-paginated hashtag timeline.
  Future<Map<String, dynamic>> getHashtagTimeline(
    String tag, {
    int limit = 20,
    String? cursor,
  }) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}').replace(
        queryParameters: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'before': cursor,
        },
      ),
    );
  }

  /// Follows a hashtag as a private viewer-interest signal for Explore.
  Future<Map<String, dynamic>> followHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'POST',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
      body: const {},
    );
  }

  /// Removes the current viewer's hashtag-interest signal.
  Future<Map<String, dynamic>> unfollowHashtag(String tag) {
    final normalized = _normalizeHashtag(tag);
    return _request(
      'DELETE',
      baseUri.resolve('/api/hashtags/${Uri.encodeComponent(normalized)}/follow'),
    );
  }

  String _normalizeHashtag(String tag) {
    final normalized = tag.trim().replaceFirst(RegExp(r'^#'), '');
    if (normalized.isEmpty || normalized.runes.length > 64 ||
        normalized.contains(RegExp(r'[^\p{L}\p{N}_]', unicode: true))) {
      throw ArgumentError.value(tag, 'tag', 'Hashtag must contain 1-64 letters, numbers or underscores');
    }
    return normalized;
  }

  Future<Map<String, dynamic>> search({
    required String query,
    String kind = 'all',
    int limit = 20,
    String? from,
    String? since,
    String? until,
    String? language,
    String sort = 'latest',
    bool mediaOnly = false,
    bool videoOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/search').replace(queryParameters: {
        'q': query,
        'kind': kind,
        'limit': '$limit',
        'sort': sort,
        if (from != null && from.trim().isNotEmpty)
          'from': from.trim().replaceFirst(RegExp(r'^@'), ''),
        if (since != null && since.trim().isNotEmpty) 'since': since.trim(),
        if (until != null && until.trim().isNotEmpty) 'until': until.trim(),
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim().toLowerCase(),
        if (mediaOnly) 'media_only': 'true',
        if (videoOnly) 'video_only': 'true',
      }));

  Future<Map<String, dynamic>> listPolls({int limit = 20, int offset = 0}) =>
      _request('GET', baseUri.resolve('/api/social/polls').replace(queryParameters: {
        'limit': '$limit',
        'offset': '$offset',
      }));

  Future<Map<String, dynamic>> getPoll(String pollId) =>
      _request('GET', baseUri.resolve('/api/social/polls/$pollId'));

  Future<Map<String, dynamic>> createPoll({
    required String question,
    String description = '',
    required List<String> options,
    DateTime? endsAt,
    String mediaObjectKey = '',
  }) =>
      _request('POST', baseUri.resolve('/api/social/polls'), body: {
        'question': question,
        'description': description,
        'options': options,
        if (endsAt != null) 'ends_at': endsAt.toUtc().toIso8601String(),
        if (mediaObjectKey.isNotEmpty) 'media_object_key': mediaObjectKey,
      });

  Future<Map<String, dynamic>> votePoll(String pollId, String optionId) =>
      _request('POST', baseUri.resolve('/api/social/polls/$pollId/vote'),
          body: {'option_id': optionId});

  Future<Map<String, dynamic>> getMyNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/notification-preferences'));

  Future<Map<String, dynamic>> updateMyNotificationPreferences({
    bool? pushSocialEnabled,
    bool? pushWalletEnabled,
    bool? pushMessagesEnabled,
    bool? pushCommerceEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/notification-preferences'),
        body: {
          if (pushSocialEnabled != null) 'push_social_enabled': pushSocialEnabled,
          if (pushWalletEnabled != null) 'push_wallet_enabled': pushWalletEnabled,
          if (pushMessagesEnabled != null) 'push_messages_enabled': pushMessagesEnabled,
          if (pushCommerceEnabled != null) 'push_commerce_enabled': pushCommerceEnabled,
        },
      );

  /// Registers or refreshes this authenticated account's provider token.
  /// The Backend encrypts the token and never returns it in API responses.
  Future<Map<String, dynamic>> registerPushDevice({
    required String platform,
    required String provider,
    required String token,
  }) {
    final normalizedPlatform = platform.trim().toLowerCase();
    final normalizedProvider = provider.trim().toLowerCase();
    final normalizedToken = token;
    if (!const {'android', 'ios'}.contains(normalizedPlatform) ||
        (normalizedPlatform == 'android' && normalizedProvider != 'fcm') ||
        (normalizedPlatform == 'ios' &&
            !const {'fcm', 'apns'}.contains(normalizedProvider)) ||
        normalizedToken.length < 32 ||
        normalizedToken.length > 4096 ||
        normalizedToken != normalizedToken.trim() ||
        RegExp(r'\s').hasMatch(normalizedToken)) {
      throw ArgumentError('Invalid push device registration.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/me/push-devices'),
      body: {
        'platform': normalizedPlatform,
        'provider': normalizedProvider,
        'token': normalizedToken,
      },
    );
  }

  Future<Map<String, dynamic>> listPushDevices() =>
      _request('GET', baseUri.resolve('/api/me/push-devices'));

  Future<Map<String, dynamic>> revokePushDevice(String deviceId) {
    final normalizedId = deviceId.trim().toLowerCase();
    if (!_isCanonicalAccountId(normalizedId)) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Invalid push device UUID');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/me/push-devices/$normalizedId'),
    );
  }

  Future<Map<String, dynamic>> listNotifications({
    int limit = 30,
    String? cursor,
    String category = 'all',
    bool unreadOnly = false,
  }) =>
      _request('GET', baseUri.resolve('/api/social/notifications')
          .replace(queryParameters: {
            'limit': '$limit',
            'category': category,
            'unread_only': '$unreadOnly',
            if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          }));

  /// Opens the authenticated Backend notification stream. The Backend
  /// reads the canonical notification inbox from its own PostgreSQL database;
  /// the client never calls internal services directly. Reconnect with the returned stream_cursor.
  Stream<Map<String, dynamic>> streamNotifications({String? lastEventId}) async* {
    Future<http.StreamedResponse> sendStream() async {
      final request = http.Request(
        'GET',
        baseUri.resolve('/api/social/notifications/stream'),
      );
      request.headers.addAll(await _headers());
      request.headers['Accept'] = 'text/event-stream';
      if (lastEventId != null && lastEventId.isNotEmpty) {
        request.headers['Last-Event-ID'] = lastEventId;
      }
      return _client.send(request).timeout(const Duration(seconds: 120));
    }
    var response = await sendStream();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '') ??
          (2 << retryIndex);
      if (retryAfter > 30) break;
      await response.stream.drain<void>();
      if (retryAfter > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfter));
      }
      response = await sendStream();
    }
    if (response.statusCode != 200 ||
        !(response.headers['content-type'] ?? '').toLowerCase().startsWith('text/event-stream')) {
      _decodeObject(await http.Response.fromStream(response));
      throw BackendApiException(
        'The notification stream returned an invalid response.',
        statusCode: response.statusCode,
      );
    }

    var buffer = '';
    String? eventId;
    String? eventType;
    final dataLines = <String>[];

    Map<String, dynamic>? dispatch() {
      if (dataLines.isEmpty || eventType != null && eventType != 'notification') {
        dataLines.clear();
        eventType = null;
        return null;
      }
      final decoded = jsonDecode(dataLines.join('\n'));
      dataLines.clear();
      eventType = null;
      if (decoded is! Map) {
        throw const FormatException('Notification stream event must be a JSON object.');
      }
      return <String, dynamic>{
        ...Map<String, dynamic>.from(decoded),
        if (eventId != null) 'stream_cursor': eventId,
      };
    }

    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        final newline = buffer.indexOf('\n');
        if (newline < 0) break;
        var line = buffer.substring(0, newline);
        buffer = buffer.substring(newline + 1);
        if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
        if (line.isEmpty) {
          final item = dispatch();
          if (item != null) yield item;
        } else if (line.startsWith(':')) {
          continue;
        } else if (line.startsWith('id:')) {
          eventId = line.substring(3).trimLeft();
        } else if (line.startsWith('event:')) {
          eventType = line.substring(6).trimLeft();
        } else if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trimLeft());
        }
      }
    }
    if (buffer.isNotEmpty) {
      var line = buffer;
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.startsWith('data:')) dataLines.add(line.substring(5).trimLeft());
      if (line.startsWith('id:')) eventId = line.substring(3).trimLeft();
      if (line.startsWith('event:')) eventType = line.substring(6).trimLeft();
    }
    final finalItem = dispatch();
    if (finalItem != null) yield finalItem;
  }

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request('POST', baseUri.resolve('/api/notifications/read'),
          body: {'notificationId': notificationId});

  /// Reads a member-owned Testagram profile from Main's canonical member API.
  /// Main applies block, privacy and connected-Blogger ownership rules.
  Future<Map<String, dynamic>> getProfile(String userId) async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members').replace(queryParameters: {'userId': userId}),
    );
    final raw = response['member'];
    if (raw is! Map) {
      throw const BackendApiException('The server returned an invalid member profile.');
    }
    final profile = Map<String, dynamic>.from(raw);
    final privateAccount = profile['is_private'] == true || profile['is_private'] == 1;
    final following = profile['is_following'] == true || profile['is_following'] == 1;
    final pending = profile['request_pending'] == true || profile['request_pending'] == 1;
    profile
      ..['is_private'] = privateAccount
      ..['is_following'] = following
      ..['request_pending'] = pending
      ..['protected_account'] = privateAccount
      ..['can_view_posts'] = !privateAccount || following
      ..['is_self'] = false
      ..['followers_count'] = profile['followers'] ?? 0
      ..['following_count'] = profile['following'] ?? 0
      ..['follow_status'] = pending ? 'pending' : (following ? 'following' : 'none')
      ..['is_verified'] = (profile['verified_at'] ?? '').toString().isNotEmpty;

    var links = <Map<String, dynamic>>[];
    try {
      final linksResponse = await _request(
        'GET',
        baseUri.resolve('/api/profile/links').replace(queryParameters: {'userId': userId}),
      );
      final rawLinks = linksResponse['links'];
      links = rawLinks is List
          ? rawLinks.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
    } on BackendApiException {
      // A private profile may correctly hide its custom links from this viewer.
    }
    profile['profile_links'] = links;
    final savedSocialLinks = profile['social_links'] is Map
        ? Map<String, dynamic>.from(profile['social_links'] as Map)
        : <String, dynamic>{};
    profile['social_links'] = {
      ...savedSocialLinks,
      for (final link in links)
        (link['label'] ?? '').toString(): (link['url'] ?? '').toString(),
    };
    return {'data': profile};
  }

  /// Resolves the signed-in member through Main's session endpoint, then loads
  /// the same canonical profile DTO used for every other member.
  Future<Map<String, dynamic>> getMyProfile() async {
    final session = await _request('GET', baseUri.resolve('/api/me'));
    final user = session['user'];
    if (user is! Map || (user['id'] ?? '').toString().isEmpty) {
      throw const BackendApiException('Sign in to load your Testagram profile.');
    }
    final response = await getProfile(user['id'].toString());
    final canonical = Map<String, dynamic>.from(response['data'] as Map);
    final profile = canonical
      ..['is_self'] = true
      ..['can_view_posts'] = true
      ..['protected_account'] = false
      ..['display_name'] = profileNameFallback(canonical).isNotEmpty
          ? profileNameFallback(canonical)
          : (user['displayName'] ?? '')
      // Main's member DTO already prefers the member-owned Blogger avatar.
      // Never overwrite it with the Google provider fallback from /api/me.
      ..['avatar_url'] = canonical['avatar_url'] ?? user['avatarUrl'];
    return {'data': profile};
  }

  String profileNameFallback(dynamic profile) =>
      profile is Map ? (profile['display_name'] ?? '').toString() : '';

  /// Resolves a public Testagram handle through the authenticated Backend.
  /// The Backend applies discoverability, protected-account and block rules.
  Future<Map<String, dynamic>> resolveProfileUsername(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (!RegExp(r'^[A-Za-z0-9_.]{2,30}$').hasMatch(normalized)) {
      throw ArgumentError.value(username, 'username', 'Enter a valid Testagram username');
    }
    return callCapability('testagram.social.profile.resolve', input: {'username': normalized});
  }
  /// Updates the authenticated member's profile through Main's canonical
  /// profile-link route. Avatar and cover IDs must reference verified media
  /// already owned by this member in one of their connected Blogger blogs.
  Future<Map<String, dynamic>> updateMemberProfile({
    required String username,
    required String displayName,
    required String bio,
    required String website,
    required String location,
    String bloggerProfileUrl = '',
    String? avatarMediaAssetId,
    String? coverMediaAssetId,
    bool clearAvatar = false,
    bool clearCover = false,
    Map<String, String> socialLinks = const {},
    String headline = '',
    String pronouns = '',
    String profileCategory = '',
    Map<String, String> profileFields = const {},
  }) =>
      _request(
        'POST',
        baseUri.resolve('/api/profiles/link'),
        body: {
          'username': username,
          'displayName': displayName,
          'bloggerProfileUrl': bloggerProfileUrl,
          'bio': bio,
          'website': website,
          'location': location,
          'headline': headline,
          'pronouns': pronouns,
          'profileCategory': profileCategory,
          'profileFields': profileFields,
          'socialLinks': socialLinks,
          if (avatarMediaAssetId != null && avatarMediaAssetId.isNotEmpty)
            'avatarMediaAssetId': avatarMediaAssetId,
          if (coverMediaAssetId != null && coverMediaAssetId.isNotEmpty)
            'coverMediaAssetId': coverMediaAssetId,
          if (clearAvatar) 'clearAvatar': true,
          if (clearCover) 'clearCover': true,
        },
      );

  /// Lists only ready, verified images from the signed-in member's connected
  /// Blogger libraries. No local or third-party URL can be attached as profile media.
  Future<Map<String, dynamic>> getOwnedBloggerMedia({String? blogId}) =>
      _request(
        'GET',
        baseUri.resolve('/api/media').replace(queryParameters: {
          if (blogId != null && blogId.isNotEmpty) 'blogId': blogId,
        }),
      );

  Future<Map<String, dynamic>> updateProfileLinks(
    List<Map<String, String>> links,
  ) {
    if (links.length > 5) {
      throw ArgumentError.value(links.length, 'links', 'At most five profile links are allowed');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/profile/links'),
      body: {'links': links},
    );
  }

  /// Loads the privacy-filtered Blogger/native/public-video timeline from Main.
  /// Main currently uses bounded offset pagination; this adapter exposes the
  /// cursor shape expected by the Flutter profile UI without inventing a second API.
  Future<Map<String, dynamic>> getProfilePosts(
    String userId, {
    int limit = 20,
    String? cursor,
    bool mediaOnly = false,
  }) async {
    if (limit < 1 || limit > 50) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 50');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/posts').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rawPosts = response['posts'];
    final rows = rawPosts is List
        ? rawPosts.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
        : <Map<String, dynamic>>[];
    final mapped = rows.map((post) {
      final html = (post['html'] ?? '').toString();
      final content = html
          .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final image = (post['image'] ?? '').toString();
      final video = (post['video'] ?? '').toString();
      return <String, dynamic>{
        ...post,
        'content': content.isNotEmpty ? content : (post['title'] ?? '').toString(),
        'image_url': image,
        'is_video': video.isNotEmpty,
        'media_urls': [
          if (image.isNotEmpty) {'url': image},
          if (video.isNotEmpty) {'url': video},
        ],
        'likes_count': post['likes_count'] ?? 0,
        'replies_count': post['replies_count'] ?? 0,
      };
    }).toList();
    final visible = mediaOnly
        ? mapped.where((post) =>
            (post['image_url'] ?? '').toString().isNotEmpty ||
            post['is_video'] == true).toList()
        : mapped;
    final hasMore = response['hasMore'] == true;
    final nextOffset = offset + rows.length;
    return {
      'data': {
        'posts': visible,
        'has_more': hasMore,
        'next_cursor': hasMore ? '$nextOffset' : '',
      },
    };
  }

  /// Loads replies or reposts authored by a member from Main's unified activity API.
  Future<Map<String, dynamic>> getProfileActivity(
    String userId, {
    required String kind,
    int limit = 20,
    int offset = 0,
  }) async {
    if (!const {'replies', 'reposts'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected replies or reposts');
    }
    if (limit < 1 || limit > 40 || offset < 0 || offset > 10000) {
      throw ArgumentError('Profile activity pagination is invalid');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/members/activity').replace(queryParameters: {
        'userId': userId,
        'kind': kind,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['activity'] is List
        ? (response['activity'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    return {
      'data': {
        'activity': rows,
        'has_more': response['hasMore'] == true,
        'next_offset': offset + rows.length,
      },
    };
  }

  /// Main returns up to 100 privacy-filtered connections per request.
  Future<Map<String, dynamic>> listProfileConnections(
    String userId, {
    required String kind,
    int limit = 30,
    String? cursor,
  }) async {
    if (!const {'followers', 'following'}.contains(kind)) {
      throw ArgumentError.value(kind, 'kind', 'Expected followers or following');
    }
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    if (offset < 0 || offset > 10000) {
      throw ArgumentError.value(cursor, 'cursor', 'Offset must be between 0 and 10000');
    }
    final response = await _request(
      'GET',
      baseUri.resolve('/api/$kind').replace(queryParameters: {
        'userId': userId,
        'limit': '$limit',
        'offset': '$offset',
      }),
    );
    final rows = response['members'] is List
        ? (response['members'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
    final next = offset + rows.length;
    final hasMore = response['hasMore'] == true;
    return {
      'data': {
        'items': rows,
        'next_cursor': hasMore ? '$next' : '',
        'has_more': hasMore && next > offset,
      },
    };
  }

  Future<Map<String, dynamic>> getFollowState(String targetUserId) async {
    final response = await getProfile(targetUserId);
    final profile = response['data'] as Map;
    return {
      'following': profile['is_following'] == true || profile['is_following'] == 1,
      'pending': profile['follow_status'] == 'pending',
    };
  }

  Future<Map<String, dynamic>> followUser(String targetUserId) =>
      _request('POST', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});

  Future<Map<String, dynamic>> unfollowUser(String targetUserId) =>
      _request('DELETE', baseUri.resolve('/api/follows'), body: {'userId': targetUserId});
  // Keep the client-side UUID rules identical to Backend socialUUIDPattern.
  // The Backend accepts RFC UUID versions 1-8 and the RFC variant bits only.
  bool _isCanonicalAccountId(String id) {
    if (id.length != 36) return false;
    final version = id.codeUnitAt(14);
    final variant = id.codeUnitAt(19);
    if (version < 49 || version > 56) return false;
    if (variant != 56 && variant != 57 && variant != 97 && variant != 98) return false;
    for (var index = 0; index < id.length; index++) {
      if (const {8, 13, 18, 23}.contains(index)) {
        if (id[index] != '-') return false;
        continue;
      }
      final code = id.codeUnitAt(index);
      final isDigit = code >= 48 && code <= 57;
      final isLowerHex = code >= 97 && code <= 102;
      if (!isDigit && !isLowerHex) return false;
      if (index == 14 && !'12345678'.contains(id[index])) return false;
      if (index == 19 && !'89ab'.contains(id[index])) return false;
    }
    return true;
  }
  /// Blocks a Testagram account. The Backend removes both directions of follow.
  Future<Map<String, dynamic>> blockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('POST', baseUri.resolve('/api/blocks'),
        body: {'userId': id});
  }

  /// Removes only the caller's block; previous follows are not restored.
  Future<Map<String, dynamic>> unblockUser(String targetUserId) {
    final id = targetUserId.trim().toLowerCase();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(targetUserId, 'targetUserId', 'Invalid Testagram account UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/blocks'),
        body: {'userId': id}, includeDeleteBody: true);
  }

  /// Reads the canonical federation preference through the public Backend API.
  /// The Testagram native access token is attached by the shared authenticated request path.
  Future<Map<String, dynamic>> getMyFederationPreference() =>
      _request('GET', baseUri.resolve('/api/me/federation'));

  /// Updates federation opt-in. Backend remains authoritative for account
  /// status, discoverability, privacy and rollout eligibility.
  Future<Map<String, dynamic>> updateMyFederationPreference({required bool enabled}) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/federation'),
        body: {'enabled': enabled},
      );

  /// Reads explicit opt-in settings for Testagram social activity emails.
  Future<Map<String, dynamic>> getMyEmailNotificationPreferences() =>
      _request('GET', baseUri.resolve('/api/me/email-notifications'));

  /// Saves granular consent for new-follower and new-post email notifications.
  Future<Map<String, dynamic>> updateMyEmailNotificationPreferences({
    required bool newFollowerEmailEnabled,
    required bool newPostEmailEnabled,
  }) =>
      _request(
        'PUT',
        baseUri.resolve('/api/me/email-notifications'),
        body: {
          'new_follower_email_enabled': newFollowerEmailEnabled,
          'new_post_email_enabled': newPostEmailEnabled,
        },
      );

  /// Lists remote ActivityPub and Bluesky authors followed by this native
  /// Testagram account. Remote identities remain distinct from local accounts.
  Future<Map<String, dynamic>> listRemoteAuthorSubscriptions() =>
      _request('GET', baseUri.resolve('/api/federation/subscriptions'));

  /// Subscribes to a canonical ActivityPub actor URI or Bluesky DID.
  /// The Backend/Federation services verify the identity before it is feed-eligible.
  Future<Map<String, dynamic>> subscribeRemoteAuthor({
    required String protocol,
    required String identity,
    String handle = '',
  }) {
    final normalizedProtocol = protocol.trim().toLowerCase();
    final normalizedIdentity = identity.trim();
    final normalizedHandle = handle.trim();
    if (normalizedProtocol == 'activitypub') {
      final uri = Uri.tryParse(normalizedIdentity);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
          uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
          normalizedIdentity.length > 2048) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical HTTPS ActivityPub actor URI');
      }
    } else if (normalizedProtocol == 'bluesky') {
      if (!RegExp(r'^did:(plc:[a-z2-7]{24}|web:[^\s/?#@]+)$').hasMatch(normalizedIdentity) ||
          normalizedIdentity.length > 512) {
        throw ArgumentError.value(identity, 'identity', 'Use a canonical Bluesky DID');
      }
    } else {
      throw ArgumentError.value(protocol, 'protocol', 'Protocol must be activitypub or bluesky');
    }
    if (normalizedHandle.length > 256) {
      throw ArgumentError.value(handle, 'handle', 'Remote display handle is too long');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/federation/subscriptions'),
      body: {
        'protocol': normalizedProtocol,
        'identity': normalizedIdentity,
        if (normalizedHandle.isNotEmpty) 'handle': normalizedHandle,
      },
    );
  }

  /// Removes only this user's remote-author subscription.
  Future<Map<String, dynamic>> unsubscribeRemoteAuthor(String subscriptionId) {
    final id = subscriptionId.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(id)) {
      throw ArgumentError.value(subscriptionId, 'subscriptionId', 'Invalid subscription UUID');
    }
    return _request('DELETE', baseUri.resolve('/api/federation/subscriptions/$id'));
  }

  /// Reads the authenticated user's wallet from the native Backend ledger.
  Future<Map<String, dynamic>> getWalletBalance({String currency = 'KES'}) =>
      callCapability('testagram.wallet.balance', input: {'currency': currency});

  /// Lists the authenticated user's wallet transactions (Backend maximum: 100).
  Future<Map<String, dynamic>> listWalletTransactions({int limit = 50}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Limit must be between 1 and 100');
    }
    return callCapability('testagram.wallet.transactions.list', input: {'limit': limit});
  }

  /// Resolves a recipient username before the user confirms a transfer.
  Future<Map<String, dynamic>> resolveWalletRecipient(String username) {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (normalized.length < 2 || normalized.length > 30) {
      throw ArgumentError.value(username, 'username', 'Enter a valid recipient username');
    }
    return callCapability('testagram.wallet.recipient.resolve', input: {'username': normalized});
  }

  /// Transfers funds using a client-generated idempotency key.
  Future<Map<String, dynamic>> transferWalletFunds({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty || normalizedAmount == null ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.transfer', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note,
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Looks up a previously submitted transfer by its sender-scoped idempotency key.
  /// This is read-only and is used to reconcile a lost response after app restart.
  Future<Map<String, dynamic>> getWalletTransferStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability(
      'testagram.wallet.transfer.status',
      input: {'idempotency_key': key},
    );
  }

  /// Sends a creator tip from the authenticated user's KES wallet.
  /// The Backend records it as a distinct, idempotent ledger transfer.
  Future<Map<String, dynamic>> tipWalletCreator({
    required String recipientId,
    required String amount,
    String note = '',
    required String idempotencyKey,
  }) {
    final normalizedAmount = normalizeKesAmount(amount);
    if (recipientId.trim().isEmpty ||
        normalizedAmount == null ||
        idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128 ||
        note.length > 280) {
      throw ArgumentError('Recipient, amount, note or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.tip', input: {
      'recipient_id': recipientId.trim(),
      'amount': normalizedAmount,
      'note': note.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Starts a KES-only M-Pesa STK Push. Settlement is confirmed asynchronously
  /// by the signed provider callback; a successful request is not a credit.
  Future<Map<String, dynamic>> requestMpesaTopUp({
    required String phone,
    required int amountKes,
    required String idempotencyKey,
  }) {
    if (amountKes < 10 || amountKes > 150000 ||
        idempotencyKey.trim().length < 8 || idempotencyKey.trim().length > 128) {
      throw ArgumentError('Amount or idempotency key is invalid');
    }
    return callCapability('testagram.wallet.mpesa.stk_push', input: {
      'phone': phone.trim(),
      'amount_kes': amountKes,
      'currency': 'KES',
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  /// Reads the server-side settlement state for an M-Pesa checkout request.
  Future<Map<String, dynamic>> getMpesaTopUpStatus(String checkoutRequestId) {
    if (checkoutRequestId.trim().isEmpty || checkoutRequestId.length > 128) {
      throw ArgumentError.value(checkoutRequestId, 'checkoutRequestId');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {
      'checkout_request_id': checkoutRequestId.trim(),
    });
  }

  /// Recovers an ambiguous M-Pesa attempt by its owner-scoped idempotency key.
  Future<Map<String, dynamic>> getMpesaTopUpAttemptStatus(String idempotencyKey) {
    final key = idempotencyKey.trim();
    if (key.length < 8 || key.length > 128) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    return callCapability('testagram.wallet.mpesa.status', input: {'idempotency_key': key});
  }
  /// Native Backend conversation list. Only active memberships are returned.
  Future<Map<String, dynamic>> listConversations({int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return callCapability('testagram.conversations.list', input: {'limit': limit});
  }

  /// Creates or reuses a one-to-one conversation. Group creation remains
  /// disabled until the Backend exposes explicit invitation acceptance.
  Future<Map<String, dynamic>> createConversation(List<String> memberIds, {String title = ''}) {
    if (memberIds.length != 1) {
      throw ArgumentError.value(memberIds, 'memberIds', 'Provide exactly one recipient');
    }
    return callCapability('testagram.conversations.create', input: {
      'member_ids': memberIds,
      if (title.trim().isNotEmpty) 'title': title.trim(),
    });
  }

  /// Lists encrypted message envelopes for an active conversation membership.
  Future<Map<String, dynamic>> listMessages(String conversationId, {int limit = 50, String? cursor}) {
    if (conversationId.trim().isEmpty || limit < 1 || limit > 100) {
      throw ArgumentError('Conversation ID or message limit is invalid');
    }
    return callCapability('testagram.messages.list', input: {
      'conversation_id': conversationId.trim(),
      'limit': limit,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    });
  }

  /// Writes a message only after the caller has encrypted it locally.
  /// This method accepts ciphertext and never accepts plaintext body text.
  Future<Map<String, dynamic>> sendEncryptedMessage({
    required String conversationId,
    required String ciphertext,
    required String nonce,
    required String clientMessageId,
    required int epoch,
    String aad = '',
  }) {
    if (conversationId.trim().isEmpty || ciphertext.isEmpty || nonce.isEmpty ||
        clientMessageId.trim().isEmpty || epoch < 1) {
      throw ArgumentError('Encrypted message envelope is incomplete');
    }
    return callCapability('testagram.messages.send_encrypted', input: {
      'conversation_id': conversationId.trim(),
      'ciphertext': ciphertext,
      'nonce': nonce,
      'client_message_id': clientMessageId.trim(),
      'e2ee_epoch': epoch,
      'aad': aad,
    });
  }

  Future<Map<String, dynamic>> deleteMessage(String messageId) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.delete', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> reactToMessage({
    required String messageId,
    String reaction = '❤️',
    bool remove = false,
  }) {
    if (!_isCanonicalAccountId(messageId)) throw ArgumentError.value(messageId, 'messageId');
    final emoji = reaction.trim();
    if (emoji.isEmpty || emoji.length > 32) throw ArgumentError.value(reaction, 'reaction');
    return callCapability('testagram.messages.react', input: {
      'message_id': messageId.trim(),
      'reaction': emoji,
      'remove': remove,
    });
  }
  Future<Map<String, dynamic>> markMessageRead(String messageId) {
    if (messageId.trim().isEmpty) throw ArgumentError.value(messageId, 'messageId');
    return callCapability('testagram.messages.mark_read', input: {'message_id': messageId.trim()});
  }

  Future<Map<String, dynamic>> listConversationCalls(String conversationId) {
    if (conversationId.trim().isEmpty) throw ArgumentError.value(conversationId, 'conversationId');
    return callCapability('testagram.calls.list', input: {'conversation_id': conversationId.trim()});
  }

  Future<Map<String, dynamic>> getCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.get', input: {'call_id': callId.trim()});
  }

  /// Creates a one-to-one P2P session and returns scoped signaling and TURN credentials.
  /// A ringing session is not connected media until WebRTC reaches a connected state.
  Future<Map<String, dynamic>> createCallSession(String conversationId, {String kind = 'video'}) {
    if (conversationId.trim().isEmpty || !const {'voice', 'video'}.contains(kind)) {
      throw ArgumentError('Call session parameters are invalid');
    }
    return callCapability('testagram.calls.create', input: {
      'conversation_id': conversationId.trim(),
      'kind': kind,
    });
  }

  Future<Map<String, dynamic>> joinCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.join', input: {'call_id': callId.trim()});
  }

  /// Renews the short-lived signaling ticket for an active call participant.
  /// The Backend rechecks call membership and issues fresh TURN credentials.
  Future<Map<String, dynamic>> getCallMediaToken(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.media.token', input: {'call_id': callId.trim()});
  }

  Future<Map<String, dynamic>> endCallSession(String callId) {
    if (callId.trim().isEmpty) throw ArgumentError.value(callId, 'callId');
    return callCapability('testagram.calls.end', input: {'call_id': callId.trim()});
  }

  /// Lists live Audio Spaces using the canonical Backend authorization boundary.
  Future<Map<String, dynamic>> listLiveAudioSpaces() =>
      callCapability('testagram.audio_spaces.list_live');

  Future<Map<String, dynamic>> getAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.get', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> getMyAudioSpaceStatus(String spaceId) =>
      callCapability('testagram.audio_spaces.my_status', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> createAudioSpace({
    required String title,
    String description = '',
    int maxAudience = 1000,
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000 ||
        maxAudience < 2 || maxAudience > 10000) {
      throw ArgumentError('Audio Space title, description or audience limit is invalid');
    }
    return callCapability('testagram.audio_spaces.create', input: {
      'title': name,
      'description': description.trim(),
      'max_audience': maxAudience,
    });
  }

  Future<Map<String, dynamic>> joinAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.join', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> leaveAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.leave', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> requestAudioSpaceSpeaker(String spaceId) =>
      callCapability('testagram.audio_spaces.request_speaker', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> listAudioSpaceSpeakerRequests(String spaceId) =>
      callCapability('testagram.audio_spaces.pending_speaker_requests', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> decideAudioSpaceSpeaker({
    required String spaceId,
    required String userId,
    required bool approve,
  }) {
    if (userId.trim().isEmpty || userId.length > 64) {
      throw ArgumentError.value(userId, 'userId');
    }
    return callCapability('testagram.audio_spaces.decide_speaker', input: {
      'space_id': _requiredSpaceId(spaceId),
      'user_id': userId.trim(),
      'decision': approve ? 'approved' : 'denied',
    });
  }

  Future<Map<String, dynamic>> updateAudioSpace({
    required String spaceId,
    required String title,
    String description = '',
  }) {
    final name = title.trim();
    if (name.isEmpty || name.length > 120 || description.length > 2000) {
      throw ArgumentError('Audio Space update is invalid');
    }
    return callCapability('testagram.audio_spaces.update', input: {
      'space_id': _requiredSpaceId(spaceId),
      'title': name,
      'description': description.trim(),
    });
  }

  Future<Map<String, dynamic>> endAudioSpace(String spaceId) =>
      callCapability('testagram.audio_spaces.end', input: {'space_id': _requiredSpaceId(spaceId)});

  Future<Map<String, dynamic>> sendAudioSpaceSuperchat({
    required String spaceId,
    required String message,
    required String amount,
    required String idempotencyKey,
  }) {
    if (message.trim().isEmpty || utf8.encode(message.trim()).length > 280 ||
        amount.trim().isEmpty || idempotencyKey.trim().length < 8 ||
        idempotencyKey.trim().length > 128) {
      throw ArgumentError('Audio Space Super Chat details are invalid');
    }
    return callCapability('testagram.audio_spaces.superchat', input: {
      'space_id': _requiredSpaceId(spaceId),
      'message': message.trim(),
      'amount': amount.trim(),
      'idempotency_key': idempotencyKey.trim(),
    });
  }

  String _requiredSpaceId(String value) {
    final id = value.trim();
    if (id.isEmpty || id.length > 64) throw ArgumentError.value(value, 'spaceId');
    return id;
  }

  /// Follow-request moderation uses Main's canonical follow-request handlers.
  Future<Map<String, dynamic>> listFollowRequests() async {
    final response = await _request('GET', baseUri.resolve('/api/follow-requests'));
    final rows = response['requests'] is List
        ? (response['requests'] as List).whereType<Map>().map((item) {
            final row = Map<String, dynamic>.from(item);
            return {...row, 'user_id': row['requester_id'] ?? row['user_id']};
          }).toList()
        : <Map<String, dynamic>>[];
    return {'data': {'items': rows}};
  }

  Future<Map<String, dynamic>> acceptFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'accept'});
  }

  Future<Map<String, dynamic>> rejectFollowRequest(String followerId) {
    if (followerId.trim().isEmpty || followerId.length > 64) {
      throw ArgumentError.value(followerId, 'followerId');
    }
    return _request('POST', baseUri.resolve('/api/follow-requests'),
        body: {'requesterId': followerId.trim(), 'action': 'reject'});
  }

  Future<Map<String, dynamic>> getPostPoll(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/poll'));
  }

  Future<Map<String, dynamic>> getPostReactionState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reaction'));
  }

  Future<Map<String, dynamic>> getPostRepostState(String postId) {
    if (postId.trim().isEmpty || postId.length > 64) {
      throw ArgumentError.value(postId, 'postId');
    }
    return _request('GET', baseUri.resolve('/api/social/posts/${Uri.encodeComponent(postId.trim())}/reposts'));
  }

  Future<Map<String, dynamic>> getPublicFeed({int limit = 20, String? before}) {
    if (limit < 1 || limit > 50) throw ArgumentError.value(limit, 'limit');
    final query = <String, String>{'limit': '$limit'};
    if (before != null && before.trim().isNotEmpty) query['before'] = before.trim();
    return _request('GET', baseUri.resolve('/api/feed/public').replace(queryParameters: query));
  }

  String _requiredThreadId(String value) {
    final id = value.trim();
    if (!_isCanonicalAccountId(id.toLowerCase())) {
      throw ArgumentError.value(value, 'threadId', 'Invalid Testagram thread UUID');
    }
    return id.toLowerCase();
  }

  Future<Map<String, dynamic>> getThread(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> deleteThread(String threadId) =>
      _request('DELETE', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}'));

  Future<Map<String, dynamic>> listThreadLikes(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadLikeState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/likes/state'));

  Future<Map<String, dynamic>> listThreadReposts(String threadId, {int limit = 50}) {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    return _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts')
        .replace(queryParameters: {'limit': '$limit'}));
  }

  Future<Map<String, dynamic>> getThreadRepostState(String threadId) =>
      _request('GET', baseUri.resolve('/api/threads/${_requiredThreadId(threadId)}/reposts/state'));

  Future<Map<String, dynamic>> getThreadLikeStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/likes/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadRepostStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/reposts/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getThreadBookmarkStates(List<String> threadIds) {
    final ids = threadIds.map((id) => id.trim().toLowerCase()).toList();
    if (ids.length > 100 || ids.any((id) => !_isCanonicalAccountId(id))) {
      throw ArgumentError('Provide up to 100 valid thread IDs');
    }
    return _request('POST', baseUri.resolve('/api/threads/bookmarks/states'), body: {'thread_ids': ids});
  }

  Future<Map<String, dynamic>> getBrowsingHistory() =>
      _request('GET', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> recordBrowsingHistory({
    required String entityType,
    required String entityId,
    Map<String, dynamic> metadata = const {},
  }) {
    if (!const {'post', 'thread', 'video'}.contains(entityType.trim().toLowerCase()) ||
        entityId.trim().isEmpty || entityId.length > 64) {
      throw ArgumentError('Browsing history item is invalid');
    }
    return _request('POST', baseUri.resolve('/api/social/history'), body: {
      'entity_type': entityType.trim().toLowerCase(),
      'entity_id': entityId.trim(),
      'metadata': metadata,
    });
  }

  Future<Map<String, dynamic>> clearBrowsingHistory() =>
      _request('DELETE', baseUri.resolve('/api/social/history'));

  Future<Map<String, dynamic>> listOwnedMedia() =>
      _request('POST', baseUri.resolve('/api/media/list'), body: const {});

  Future<Map<String, dynamic>> getPrivateMediaDownloadUrl(String key) {
    if (key.trim().isEmpty || key.length > 1024) throw ArgumentError.value(key, 'key');
    return _request('POST', baseUri.resolve('/api/media/private-download-url'),
        body: {'key': key.trim()});
  }

  /// Calls a first-party Backend capability. Product data never bypasses
  /// the Backend and the Testagram native access token is attached by the shared request path.
  Future<List<Map<String, dynamic>>> getCreatorVideoChannels() async {
    final result = await _request('GET', baseUri.resolve('/api/video/channels'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator channel list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> getPublicVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'GET',
      baseUri.resolve('/api/video/channels/$id'),
      authenticated: false,
    );
  }

  Future<Map<String, dynamic>> subscribeToCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<Map<String, dynamic>> unsubscribeFromCreatorVideoChannel(String channelId) {
    final id = channelId.trim();
    if (!_isCanonicalAccountId(id)) {
      throw ArgumentError.value(channelId, 'channelId', 'A valid Testagram channel UUID is required.');
    }
    return _request(
      'DELETE',
      baseUri.resolve('/api/video/channels/$id/subscribe'),
    );
  }

  Future<List<Map<String, dynamic>>> getCreatorVideos() async {
    final result = await _request('GET', baseUri.resolve('/api/video/uploads'));
    final raw = result['items'];
    if (raw is! List) {
      throw const BackendApiException('The Backend returned an invalid creator video list.');
    }
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((item) => (item['id'] ?? '').toString().isNotEmpty)
        .toList();
  }

  Future<Map<String, dynamic>> createCreatorVideoChannel({
    required String handle,
    required String name,
    String description = '',
  }) {
    final normalizedHandle = handle.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final normalizedName = name.trim();
    final validHandle = normalizedHandle.length >= 3 && normalizedHandle.length <= 40 &&
        normalizedHandle.split('').every((character) => RegExp(r'[a-z0-9._-]').hasMatch(character));
    if (!validHandle || normalizedName.isEmpty || normalizedName.length > 120 || description.length > 2000) {
      throw ArgumentError('Enter a valid channel handle, name and description.');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/video/channels'),
      body: {
        'handle': normalizedHandle,
        'name': normalizedName,
        'description': description.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> uploadCreatorVideo({
    required String filePath,
    required String channelId,
    required String title,
    String description = '',
  }) async {
    final normalizedTitle = title.trim();
    final filename = filePath.split('/').last;
    final extension = filename.contains('.') ? filename.substring(filename.lastIndexOf('.')).toLowerCase() : '';
    if (filePath.trim().isEmpty || channelId.trim().isEmpty || normalizedTitle.isEmpty ||
        normalizedTitle.length > 200 || description.length > 4000 ||
        !const {'.mp4', '.mov', '.mkv', '.webm'}.contains(extension)) {
      throw ArgumentError('Choose a valid MP4, MOV, MKV or WebM video and enter its title.');
    }
    Future<http.Response> send({bool forceRefresh = false}) async {
      final request = http.MultipartRequest('POST', baseUri.resolve('/api/video/uploads'))
        ..headers.addAll(await _headers(forceRefresh: forceRefresh))
        ..fields['channel_id'] = channelId
        ..fields['title'] = normalizedTitle
        ..fields['description'] = description.trim()
        ..fields['visibility'] = 'private'
        ..files.add(await http.MultipartFile.fromPath('video', filePath));
      final streamed = await _client.send(request).timeout(const Duration(hours: 2));
      return http.Response.fromStream(streamed);
    }
    http.Response response;
    try {
      response = await send();
      if (response.statusCode == 401) response = await send(forceRefresh: true);
    } on TimeoutException {
      throw const BackendApiException('Upload status is unknown after the connection timed out. Do not retry the same file until the upload has been checked.');
    } on http.ClientException {
      throw const BackendApiException('The upload connection was interrupted. Its final status is unknown; do not retry the same file until it has been checked.');
    }
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> getCreatorVideoStatus(String videoId) {
    return _request('GET', baseUri.resolve('/api/video/uploads/$videoId'));
  }

  Future<Map<String, dynamic>> publishCreatorVideo(String videoId) {
    return _request('POST', baseUri.resolve('/api/video/uploads/$videoId/publish'));
  }

  Future<void> deleteCreatorVideo(String videoId) async {
    final id = videoId.trim();
    final parts = id.split('-');
    final validId = parts.length == 5 &&
        parts[0].length == 8 &&
        parts[1].length == 4 &&
        parts[2].length == 4 &&
        parts[3].length == 4 &&
        parts[4].length == 12 &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(parts.join());
    if (!validId) {
      throw ArgumentError.value(videoId, 'videoId', 'A valid video ID is required.');
    }
    await _request('DELETE', baseUri.resolve('/api/video/uploads/$id'));
  }

  Future<List<String>> getCreatorVideoChannelSubscriptions() async {
    final response = await _request(
      'GET',
      baseUri.resolve('/api/video/subscriptions'),
    );
    final items = response['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => (item['channel_id'] ?? '').toString())
        .where((id) => _isCanonicalAccountId(id))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> getVideoFeed() async {
    // The TV feed is public. Do not make anonymous viewing depend on a
    // native account token; the Backend enforces visibility on the feed.
    final response = await _retrySafeReadDuringWake(() => _client.get(
      baseUri.resolve('/api/video/feed'),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 120)));
    return _decodeList(response);
  }

  Uri videoManifestUri(String videoId) =>
      baseUri.resolve('/api/video/uploads/$videoId/manifest');

  // Manifest and HLS segment access is authorized by the short-lived,
  // video-scoped playback token in the Backend redirect, not account identity.
  Future<Map<String, String>> videoPlaybackHeaders() async => const {};

  Future<void> recordVideoView(String videoId, String session) async {
    if (session.length < 8 ||
        session.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(session)) {
      throw ArgumentError.value(session, 'session', 'Invalid playback session identifier');
    }
    final response = await _client.post(
      baseUri.resolve('/api/video/uploads/$videoId/view'),
      headers: {
        'Accept': 'application/json',
        'X-Playback-Session': session,
      },
    ).timeout(const Duration(seconds: 120));
    _decodeObject(response);
  }
  Future<bool> likeVideo(String videoId) async {
    final result = await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/like'));
    return result['liked'] == true;
  }

  Future<List<Map<String, dynamic>>> getVideoComments(String videoId) =>
      _requestList(baseUri.resolve('/api/video/uploads/$videoId/comments'));

  Future<void> addVideoComment(String videoId, String body) async {
    final value = body.trim();
    if (value.isEmpty || value.length > 4000) {
      throw const BackendApiException('Comments must contain 1–4000 characters.');
    }
    await _request('POST', baseUri.resolve('/api/video/uploads/$videoId/comments'),
        body: {'body': value});
  }

  Future<List<Map<String, dynamic>>> _requestList(Uri uri) async {
    Future<http.Response> send({bool forceRefresh = false}) async =>
        _client.get(uri, headers: await _headers(forceRefresh: forceRefresh))
            .timeout(const Duration(seconds: 120));
    var forceRefresh = false;
    var response = await send();
    if (response.statusCode == 401) {
      forceRefresh = true;
      response = await send(forceRefresh: true);
    }
    response = await _retrySafeReadDuringWake(
      () => send(forceRefresh: forceRefresh),
      initialResponse: response,
    );
    return _decodeList(response);
  }

  // All read-only API surfaces share the same bounded recovery behavior.
  // The edge has already attempted the provider wake; these retries allow a
  // slow application/database cold start to finish without replaying writes.
  Future<http.Response> _retrySafeReadDuringWake(
    Future<http.Response> Function() send, {
    http.Response? initialResponse,
  }) async {
    var response = initialResponse ?? await send();
    for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
      if (response.statusCode != 503 ||
          response.headers['x-testagram-recovery'] != 'attempted') {
        break;
      }
      final retryAfterSeconds =
          _retryAfterSeconds(response) ?? (2 << retryIndex);
      if (retryAfterSeconds > 30) break;
      if (retryAfterSeconds > 0) {
        await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
      }
      response = await send();
    }
    return response;
  }

  List<Map<String, dynamic>> _decodeList(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid list response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['message'] ?? decoded['error'] ?? 'Video request failed').toString()
          : ['Video request failed (', response.statusCode, ').'].join();
      throw BackendApiException(message, statusCode: response.statusCode);
    }
    if (decoded is! List) {
      throw const BackendApiException('The server returned an invalid list response.');
    }
    return decoded.whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<Map<String, dynamic>> callCapability(
    String capability, {
    Map<String, dynamic> input = const {},
  }) {
    if (capability.trim().isEmpty || capability.length > 128) {
      throw ArgumentError.value(capability, 'capability', 'Invalid capability name');
    }
    return _request(
      'POST',
      baseUri.resolve('/api/capability'),
      body: {'capability': capability, 'input': input},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    Map<String, String> extraHeaders = const {},
    bool authenticated = true,
    bool includeDeleteBody = false,
    void Function(int statusCode)? onResponseStatus,
  }) async {
    Future<http.Response> send(
      Map<String, String> headers, {
      Duration timeout = const Duration(seconds: 120),
    }) async {
      try {
        // InstaBox can hold the first public-port request while an idle-paused
        // machine resumes and the app listener becomes ready. Its documented
        // cold-start window can exceed the old 20-second client timeout.
        switch (method) {
          case 'GET':
            return await _client.get(uri, headers: headers).timeout(timeout);
          case 'POST':
            return await _client.post(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'PUT':
            return await _client.put(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(timeout);
          case 'DELETE':
            return await _client.delete(uri, headers: headers,
              body: includeDeleteBody ? jsonEncode(body ?? {}) : null).timeout(timeout);
          default:
            throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');
        }
      } on TimeoutException {
        throw const BackendApiException(
          'The request timed out. Check your connection and try again.',
        );
      } on http.ClientException {
        throw const BackendApiException(
          'Could not connect to Testagram. Check your connection.',
        );
      }
    }

    Map<String, String> headers = {
      if (authenticated) ...await _headers() else 'Accept': 'application/json',
      ...extraHeaders,
      if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
    };
    var response = await send(headers);

    // Native access tokens are short-lived. Retry exactly once after the
    // shared session manager rotates the refresh token. Backend auth rejects
    // before executing protected handlers, so this retry cannot duplicate a
    // successfully applied product mutation.
    if (authenticated && response.statusCode == 401) {
      headers = {
        ...await _headers(forceRefresh: true),
        ...extraHeaders,
        if (body != null || method == 'POST' || method == 'PUT' || includeDeleteBody) 'Content-Type': 'application/json',
      };
      response = await send(headers);
    }

    // An idle InstaBox machine is woken by the real request through the
    // Cloudflare gateway. The gateway marks recovery responses explicitly and
    // supplies Retry-After. Retry once only for safe reads or requests carrying
    // an endpoint-supported Idempotency-Key; never duplicate an arbitrary POST.
    final hasIdempotencyKey = headers.entries.any((entry) =>
        entry.key.toLowerCase() == 'idempotency-key' && entry.value.trim().isNotEmpty);
    // Keep mutation replay narrowly scoped. A generic Idempotency-Key never
    // makes an arbitrary write safe to replay at the client or edge.
    final idempotentPostCreate = method == 'POST' &&
        uri.path == '/api/social/posts' &&
        hasIdempotencyKey;
    // These POST capabilities are read-only lookups. The capability endpoint
    // uses POST for transport, but these exact names perform no product writes;
    // replaying the identical body after the edge confirms readiness is safe.
    final safeReadCapability = method == 'POST' &&
        uri.path == '/api/capability' &&
        const {
          'testagram.wallet.transactions.list',
          'testagram.wallet.transfer.status',
          'testagram.wallet.mpesa.status',
          'testagram.wallet.recipient.resolve',
        }.contains(body?['capability']);
    final replaySafe =
        const {'GET', 'HEAD', 'OPTIONS'}.contains(method) ||
        idempotentPostCreate ||
        safeReadCapability;
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'attempted' &&
        replaySafe) {
      // A genuine request is the InstaBox native wake-on-use trigger. Allow a
      // short, bounded cold-start window for safe reads and the one endpoint
      // whose POST contract guarantees idempotent replay. Never loop forever
      // or wait through a provider max-run cooldown.
      for (var retryIndex = 0; retryIndex < 3; retryIndex++) {
        final retryAfterSeconds =
            _retryAfterSeconds(response) ?? (2 << retryIndex);
        if (retryAfterSeconds > 30) break;
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
        if (response.statusCode != 503 ||
            response.headers['x-testagram-recovery'] != 'attempted') {
          break;
        }
      }
    }
    // The edge deliberately does not replay POST capabilities. Once it marks
    // the machine/application ready, retry only the exact read-only capability
    // allowlist above. Never replay STK Push, transfers, or arbitrary writes.
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready' &&
        safeReadCapability) {
      final retryAfterSeconds = _retryAfterSeconds(response) ?? 1;
      if (retryAfterSeconds <= 30) {
        if (retryAfterSeconds > 0) {
          await Future<void>.delayed(Duration(seconds: retryAfterSeconds));
        }
        response = await send(headers);
      }
    }
    onResponseStatus?.call(response.statusCode);
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready') {
      throw const BackendApiException(
        'Testagram is awake and ready. Check whether the action completed before submitting it again.',
        statusCode: 503,
        code: 'API_ORIGIN_RETRY_READY',
        retryAfter: Duration(seconds: 1),
      );
    }
    return _decodeObject(response);
  }

  Future<Map<String, String>> _headers({bool forceRefresh = false}) async {
    final token = await getAccessToken(forceRefresh: forceRefresh);
    if (token == null || token.trim().isEmpty) {
      throw const BackendApiException('Your session has expired. Sign in again.', statusCode: 401);
    }
    return {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  int? _retryAfterSeconds(http.Response response) {
    final value = int.tryParse(response.headers['retry-after']?.trim() ?? '');
    return value != null && value >= 0 ? value : null;
  }

  Map<String, dynamic> _decodeObject(http.Response response) {
    // HTTP 204 is a successful response with no representation. Treat it as
    // an empty object so DELETE endpoints do not fail JSON decoding.
    if (response.statusCode == 204 ||
        (response.statusCode >= 200 && response.statusCode < 300 && response.body.trim().isEmpty)) {
      return <String, dynamic>{};
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException('The server returned an invalid response.',
          statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = decoded is Map
          ? (decoded['message'] ?? (error is Map ? error['message'] : error))?.toString()
          : null;
      final retryAfterSeconds = _retryAfterSeconds(response);
      final isMachineRecovery = response.statusCode == 503 &&
          response.headers['x-testagram-recovery'] == 'attempted';
      final errorCode = error is Map
          ? error['code']?.toString()
          : isMachineRecovery && error is String
              ? error
              : null;
      final readableMessage = isMachineRecovery
          ? (retryAfterSeconds != null && retryAfterSeconds > 30
              ? 'Testagram is temporarily unavailable. Please try again in $retryAfterSeconds seconds.'
              : 'Testagram is waking up. Please try again shortly.')
          : (message?.isNotEmpty == true ? message! : 'Request failed. Please try again.');
      throw BackendApiException(
        readableMessage,
        statusCode: response.statusCode,
        code: errorCode,
        retryAfter: retryAfterSeconds == null ? null : Duration(seconds: retryAfterSeconds),
      );
    }
    if (decoded is Map<String, dynamic>) return decoded;
    throw const BackendApiException('The server returned an unexpected response.');
  }

  void close() => _client.close();
}

class BackendApiException implements Exception {
  const BackendApiException(this.message, {this.statusCode, this.code, this.retryAfter});
  final String message;
  final int? statusCode;
  /// Stable machine-readable Backend error code, when supplied by the API.
  final String? code;
  /// Server-provided wait before retrying a temporarily unavailable service.
  final Duration? retryAfter;

  @override
  String toString() => message;
}