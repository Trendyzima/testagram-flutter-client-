import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';

import 'direct_blogger_publisher.dart';
import 'package:testagram_api/testagram_api.dart';

import 'blogger_video_social_api.dart';
import 'knowledge_hub_api.dart';

class MainBloggerApiException implements Exception {
  const MainBloggerApiException(this.message, {this.statusCode, this.failureStage, this.publishStatus, this.providerStatus, this.providerAttemptId});
  final String message;
  final int? statusCode;
  final String? failureStage;
  final String? publishStatus;
  /// Definitive Blogger rejection that Main has not yet acknowledged durably.
  final int? providerStatus;
  /// Exact Main-issued provider claim this rejection belongs to.
  final String? providerAttemptId;
  @override
  String toString() => message;
}

/// Small, typed adapter for the actual Main Worker contract.
///
/// This deliberately does not call the unrelated native social API routes in
/// the legacy BackendApi. Main owns Google identity, connected Blogger blogs,
/// publishing, canonical posts and media reconciliation.
class MainBloggerApi implements BloggerVideoSocialApi, FederatedVideoSocialApi, KnowledgeHubApi {
  static const int directMail2BloggerImageMaxBytes = 3 * 1024 * 1024;
  static const int bloggerEditorImageMaxBytes = 15 * 1024 * 1024;

  static String mimeTypeForFile(XFile file) =>
      (file.mimeType ?? _mimeFromName(file.name)).toLowerCase();

  static bool supportsDirectMail2BloggerImage(int bytes, String mimeType) =>
      bytes > 0 &&
      bytes <= directMail2BloggerImageMaxBytes &&
      const {'image/jpeg', 'image/png', 'image/gif'}.contains(mimeType.toLowerCase());

  static bool supportsBloggerEditorImage(int bytes, String mimeType) =>
      bytes > 0 &&
      bytes <= bloggerEditorImageMaxBytes &&
      const {'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/avif'}
          .contains(mimeType.toLowerCase());

  MainBloggerApi({
    required this.baseUri,
    required this.getAccessToken,
    http.Client? client,
    DirectBloggerPublisher? directBloggerPublisher,
  })  : _client = client ?? http.Client(),
        _directBloggerPublisher = directBloggerPublisher ?? DirectBloggerPublisher(client: client) {
    _api = TestagramApiClient(
      baseUri: baseUri,
      tokenProvider: () => getAccessToken(forceRefresh: false),
      refreshTokenProvider: () => getAccessToken(forceRefresh: true),
      httpClient: _client,
    );
  }

  final Uri baseUri;
  final Future<String?> Function({bool forceRefresh}) getAccessToken;
  final http.Client _client;
  final DirectBloggerPublisher _directBloggerPublisher;
  String? _linkedGoogleSubject;
  String? _linkedGoogleEmail;
  final Set<String> _linkedBloggerBlogIds = <String>{};
  late final TestagramApiClient _api;

  String newIdempotencyKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String> query = const {},
    Map<String, String> extraHeaders = const {},
    bool authenticated = true,
  }) async {
    try {
      return await _api
          .request(
            method,
            path,
            body: body,
            query: query.isEmpty ? null : query,
            headers: extraHeaders,
            authenticated: authenticated,
          )
          .timeout(
            Duration(seconds: method == 'GET' ? 45 : 60),
          );
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(
        error.message,
        statusCode: error.statusCode,
      );
    } on StateError {
      throw const MainBloggerApiException(
        'Sign in to Testagram again.',
      );
    } on FormatException {
      throw const MainBloggerApiException(
        'Main returned an invalid JSON response.',
      );
    }
  }

  Future<Map<String, dynamic>> getMe() async {
    final response = await _request('GET', '/api/me');
    final onboarding = response['bloggerOnboarding'];
    if (onboarding is Map) {
      final subject = (onboarding['googleSubject'] ?? '').toString().trim();
      final email = (onboarding['googleEmail'] ?? '').toString().trim().toLowerCase();
      if (subject.isNotEmpty && email.isNotEmpty) {
        _linkedGoogleSubject = subject;
        _linkedGoogleEmail = email;
      }
    }
    _linkedBloggerBlogIds
      ..clear()
      ..addAll(
        (response['blogs'] is List ? response['blogs'] as List : const [])
            .whereType<Map>()
            .where((blog) {
              final role = (blog['role'] ?? '').toString().toUpperCase();
              return role == 'ADMIN' || role == 'AUTHOR';
            })
            .map((blog) => (blog['blog_id'] ?? '').toString())
            .where((id) => id.isNotEmpty),
      );
    return response;
  }

  @override
  Future<Map<String, dynamic>> getFederatedDiscovery({int limit = 60, int offset = 0}) =>
      _request('GET', '/api/federation/discovery', query: {
        'limit': '${limit.clamp(1, 100)}',
        'offset': '${offset.clamp(0, 50000)}',
      });

  @override
  Future<Map<String, dynamic>> setFederatedFollow({
    required String actorUrl,
    required bool following,
  }) {
    final uri = Uri.tryParse(actorUrl.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw ArgumentError.value(actorUrl, 'actorUrl', 'Use a canonical HTTPS ActivityPub actor URI');
    }
    return _request(
      following ? 'POST' : 'DELETE',
      '/api/federation/follow',
      body: {'actorUrl': uri.toString()},
    );
  }

  @override
  Future<Map<String, dynamic>> replyToFederatedPost({
    required String objectId,
    required String content,
  }) {
    final uri = Uri.tryParse(objectId.trim());
    final text = content.trim();
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasFragment) {
      throw ArgumentError.value(objectId, 'objectId', 'Use a canonical HTTPS ActivityPub object ID');
    }
    if (text.isEmpty || text.length > 5000) {
      throw ArgumentError.value(content, 'content', 'Reply must contain 1–5000 characters');
    }
    return _request(
      'POST',
      '/api/federation/replies',
      body: {'objectId': uri.toString(), 'content': text},
    );
  }

  Future<Map<String, dynamic>> getFederationSettings() =>
      _request('GET', '/api/federation/settings');

  Future<Map<String, dynamic>> followFederatedActor(String actorUrl) =>
      _request('POST', '/api/federation/follow', body: {'actorUrl': actorUrl});

  @override
  Future<Map<String, dynamic>> setFederatedInteraction({
    required String objectId,
    required String type,
    required bool active,
  }) {
    final uri = Uri.tryParse(objectId.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasFragment || uri.hasPort ||
        !const {'Like', 'Announce'}.contains(type)) {
      throw ArgumentError('A canonical HTTPS object ID and Like or Announce type are required.');
    }
    return _request(
      active ? 'POST' : 'DELETE',
      '/api/federation/interactions',
      body: {'objectId': uri.toString(), 'type': type},
    );
  }

  Future<Map<String, dynamic>> getPublicFeed({int maxResults = 40, int startIndex = 1}) =>
      _request(
        'GET',
        '/api/public/posts',
        authenticated: false,
        query: {'maxResults': '$maxResults', 'startIndex': '$startIndex'},
        extraHeaders: const {
          'Cache-Control': 'no-cache',
          'Pragma': 'no-cache',
        },
      );

  /// Returns a privacy-minimized global revision for newly indexed public Blogger content.
  Future<Map<String, dynamic>> getPublicBloggerFeedRevision() =>
      _request(
        'GET',
        '/api/public/blogger-feed-revision',
        authenticated: false,
      );

  Future<Map<String, dynamic>> refreshConnectedBlogs() =>
      _request('POST', '/api/blogs/refresh');

  /// Starts an owner-scoped Main Worker pass to import public posts from the member's connected Blogger blogs.
  Future<Map<String, dynamic>> syncConnectedBlogs() =>
      _request('POST', '/api/blogs/sync');

  /// Starts a Main-owned PKCE Blogger authorization for this native session.
  Future<Map<String, dynamic>> startBloggerAuthorization({
    required String state,
    required String codeVerifier,
  }) async {
    try {
      return await _api.startMobileBloggerAuthorization(
        state: state,
        codeVerifier: codeVerifier,
      );
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(
        error.message,
        statusCode: error.statusCode,
      );
    }
  }


  /// Returns whether each connected member-owned Blogger blog has completed
  /// its first successful public-post indexing pass.
  Future<Map<String, dynamic>> getBloggerSyncStatus() =>
      _request('GET', '/api/blogs/sync-status');


  /// Saves profile identity and a verified, member-owned Blogger avatar/cover.
  /// The Worker resolves media asset IDs against the signed-in owner's Blogger library.
  Future<Map<String, dynamic>> updateProfileLink({
    String bloggerProfileUrl = '',
    required String username,
    String bio = '',
    String website = '',
    String location = '',
    String? avatarMediaAssetId,
    String? coverMediaAssetId,
    bool clearAvatar = false,
    bool clearCover = false,
  }) =>
      _request(
        'POST',
        '/api/profiles/link',
        body: {
          'bloggerProfileUrl': bloggerProfileUrl,
          'username': username,
          'bio': bio,
          'website': website,
          'location': location,
          if (avatarMediaAssetId != null && avatarMediaAssetId.isNotEmpty)
            'avatarMediaAssetId': avatarMediaAssetId,
          if (coverMediaAssetId != null && coverMediaAssetId.isNotEmpty)
            'coverMediaAssetId': coverMediaAssetId,
          if (clearAvatar) 'clearAvatar': true,
          if (clearCover) 'clearCover': true,
        },
      );

  Future<Map<String, dynamic>> publishBloggerPost({
    required String blogId,
    required String title,
    required String content,
    List<String> labels = const [],
    String? idempotencyKey,
    String? sourceMediaAssetId,
    int? pendingProviderFailureStatus,
    String? pendingProviderFailureAttemptId,
    Future<void> Function()? onProviderFailureReceiptRecovered,
  }) async {
    final operationKey = idempotencyKey ?? newIdempotencyKey();
    final sessionToken = await getAccessToken(forceRefresh: false);
    if (sessionToken == null || sessionToken.isEmpty) {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    }
    if (pendingProviderFailureStatus != null) {
      if (pendingProviderFailureAttemptId == null ||
          !RegExp(r'^[A-Za-z0-9_-]{32,64}').hasMatch(pendingProviderFailureAttemptId)) {
        throw MainBloggerApiException(
          'The saved Blogger rejection is missing its exact provider-attempt identity. Resume safely without creating another post.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
      // Replay a definitive provider rejection receipt before asking Main to
      // resume the same operation. This closes the lost-acknowledgement gap
      // without releasing an ambiguous provider-started claim.
      try {
        final receipt = await _client
            .post(
              baseUri.resolve('/api/posts/direct-provider-failure'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
                'providerStatus': pendingProviderFailureStatus,
                'providerAttemptId': pendingProviderFailureAttemptId,
                'providerErrorCode': 'provider_rejected',
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> receiptPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(receipt.body);
          if (decoded is Map<String, dynamic>) receiptPayload = decoded;
        } on FormatException {
          // An unreadable receipt cannot release the provider-started claim.
        }
        if (receipt.statusCode == 409 &&
            receiptPayload['code'] == 'PUBLICATION_ALREADY_SUCCEEDED' &&
            receiptPayload['receipt'] is Map) {
          await onProviderFailureReceiptRecovered?.call();
          return {
            'post': Map<String, dynamic>.from(receiptPayload['receipt'] as Map),
            'publishStatus': 'succeeded',
            'route': 'direct',
            'duplicate': true,
            'reconciliationStatus': 'succeeded',
          };
        }
        if (receipt.statusCode == 409 &&
            receiptPayload['code'] == 'PROVIDER_ATTEMPT_MISMATCH') {
          // Main confirms this saved rejection belongs to an older provider
          // claim. Clear only the stale local receipt, then resume the same
          // operation; the current provider claim still fences any new insert.
          await onProviderFailureReceiptRecovered?.call();
        } else if (receipt.statusCode < 200 ||
            receipt.statusCode >= 300 ||
            receiptPayload['recorded'] != true) {
          throw MainBloggerApiException(
            (receiptPayload['error'] ?? 'Main has not durably acknowledged the Blogger provider rejection.').toString(),
            statusCode: receipt.statusCode,
            failureStage: 'direct_provider_failure_receipt',
            publishStatus: 'unknown',
            providerStatus: pendingProviderFailureStatus,
            providerAttemptId: pendingProviderFailureAttemptId,
          );
        } else {
          // Clear the persisted receipt before any fresh provider claim can be
          // attempted. Main has durably recorded this exact attempt's rejection.
          await onProviderFailureReceiptRecovered?.call();
        }
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw MainBloggerApiException(
          'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
          providerAttemptId: pendingProviderFailureAttemptId,
        );
      }
    }
    final response = await _client
        .post(
          baseUri.resolve('/api/posts'),
          headers: {
            'accept': 'application/json',
            'content-type': 'application/json',
            'authorization': 'Bearer $sessionToken',
            'Idempotency-Key': operationKey,
            'cache-control': 'no-store',
          },
          body: jsonEncode({
            'blogId': blogId,
            'title': title,
            'content': content,
            'labels': labels,
            'draft': false,
            if (sourceMediaAssetId != null && sourceMediaAssetId.isNotEmpty)
              'sourceMediaAssetId': sourceMediaAssetId,
          }),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An unstructured edge response cannot authorize a second route.
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (payload.isEmpty) {
        throw MainBloggerApiException(
          'Main returned an invalid publishing response.',
          statusCode: response.statusCode,
          publishStatus: 'unknown',
        );
      }
      return payload;
    }

    final failureStage = (payload['failureStage'] ?? '').toString();
    final hasNoDirectMediaDraft = sourceMediaAssetId == null || sourceMediaAssetId.isEmpty;
    final canUseDirectRoute = hasNoDirectMediaDraft &&
        ((response.statusCode == 429 && failureStage == 'hybrid_admission') ||
            (response.statusCode == 503 && failureStage == 'relay_unavailable'));
    // A prior direct operation must be resumed with its original key after an
    // app restart or lost response. Main's D1 ledger is the authority: only
    // these explicit direct-owned states can re-enter the direct path. A
    // hybrid Blogger-provider 429 is deliberately excluded so transport
    // switching can never bypass the shared provider quota.
    final canResumeDirectRoute = hasNoDirectMediaDraft &&
        payload['route'] == 'direct' &&
        ((response.statusCode == 409 &&
                const {'direct_admission', 'direct_provider_started'}
                    .contains(failureStage)) ||
            (response.statusCode == 429 && failureStage == 'provider'));
    if (canUseDirectRoute || canResumeDirectRoute) {
      try {
        if (_linkedGoogleSubject == null ||
            _linkedGoogleEmail == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          await getMe();
        }
        final subject = _linkedGoogleSubject;
        final email = _linkedGoogleEmail;
        if (subject == null ||
            email == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          throw const DirectBloggerPublishException(
            'The selected Blogger blog is not verified as belonging to the linked Google identity.',
          );
        }
        final admissionResponse = await _client
            .post(
              baseUri.resolve('/api/posts/direct-admit'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> admissionPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(admissionResponse.body);
          if (decoded is Map<String, dynamic>) admissionPayload = decoded;
        } on FormatException {
          // A non-JSON response cannot authorize a direct provider insert.
        }
        if (admissionResponse.statusCode < 200 ||
            admissionResponse.statusCode >= 300 ||
            admissionPayload['accepted'] != true) {
          throw MainBloggerApiException(
            (admissionPayload['error'] ?? 'Main did not admit the direct Blogger route.').toString(),
            statusCode: admissionResponse.statusCode,
            failureStage: 'direct_admission',
            publishStatus: (admissionPayload['publishStatus'] ?? 'failed').toString(),
          );
        }
        final publishMarker = (admissionPayload['publishMarker'] ?? '').toString();
        if (!RegExp(r'^tgpub_[A-Za-z0-9_-]{32}$').hasMatch(publishMarker)) {
          throw const MainBloggerApiException(
            'Main did not issue a valid direct publication marker. No Blogger post was inserted.',
            failureStage: 'direct_admission',
            publishStatus: 'failed',
          );
        }
        String? directProviderAttemptId;
        final directResult = await _directBloggerPublisher.publish(
          blogId: blogId,
          title: title,
          content: content,
          labels: labels,
          idempotencyKey: operationKey,
          publishMarker: publishMarker,
          expectedGoogleSubject: subject,
          expectedGoogleEmail: email,
          beforeInsert: () async {
            final claimResponse = await _client
                .post(
                  baseUri.resolve('/api/posts/direct-provider-claim'),
                  headers: {
                    'accept': 'application/json',
                    'content-type': 'application/json',
                    'authorization': 'Bearer $sessionToken',
                    'Idempotency-Key': operationKey,
                    'cache-control': 'no-store',
                  },
                  body: jsonEncode({
                    'blogId': blogId,
                    'idempotencyKey': operationKey,
                  }),
                )
                .timeout(const Duration(seconds: 12));
            Map<String, dynamic> claimPayload = <String, dynamic>{};
            try {
              final decoded = jsonDecode(claimResponse.body);
              if (decoded is Map<String, dynamic>) claimPayload = decoded;
            } on FormatException {
              // A non-JSON claim response must stop the provider insert.
            }
            final attemptId = (claimPayload['providerAttemptId'] ?? '').toString();
            if (claimResponse.statusCode < 200 ||
                claimResponse.statusCode >= 300 ||
                claimPayload['claimed'] != true ||
                !RegExp(r'^[A-Za-z0-9_-]{32,64}$').hasMatch(attemptId)) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            directProviderAttemptId = attemptId;
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            final attemptId = directProviderAttemptId;
            if (attemptId == null) {
              throw MainBloggerApiException(
                'The definitive Blogger rejection has no matching Main provider claim identity.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
                providerAttemptId: attemptId,
              );
            }
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerAttemptId': attemptId,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                  providerAttemptId: attemptId,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
                providerAttemptId: attemptId,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(pendingProviderFailureAttemptId)) {
        throw MainBloggerApiException(
          'The saved Blogger rejection is missing its exact provider-attempt identity. Resume safely without creating another post.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
      // Replay a definitive provider rejection receipt before asking Main to
      // resume the same operation. This closes the lost-acknowledgement gap
      // without releasing an ambiguous provider-started claim.
      try {
        final receipt = await _client
            .post(
              baseUri.resolve('/api/posts/direct-provider-failure'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
                'providerStatus': pendingProviderFailureStatus,
                'providerErrorCode': 'provider_rejected',
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> receiptPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(receipt.body);
          if (decoded is Map<String, dynamic>) receiptPayload = decoded;
        } on FormatException {
          // An unreadable receipt cannot release the provider-started claim.
        }
        if (receipt.statusCode < 200 ||
            receipt.statusCode >= 300 ||
            receiptPayload['recorded'] != true) {
          throw MainBloggerApiException(
            (receiptPayload['error'] ?? 'Main has not durably acknowledged the Blogger provider rejection.').toString(),
            statusCode: receipt.statusCode,
            failureStage: 'direct_provider_failure_receipt',
            publishStatus: 'unknown',
            providerStatus: pendingProviderFailureStatus,
          );
        }
        // Clear the persisted receipt before any fresh provider claim can be
        // attempted. Otherwise an old 429 could be replayed against a newer
        // provider-started attempt after a later timeout.
        await onProviderFailureReceiptRecovered?.call();
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw MainBloggerApiException(
          'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
    }
    final response = await _client
        .post(
          baseUri.resolve('/api/posts'),
          headers: {
            'accept': 'application/json',
            'content-type': 'application/json',
            'authorization': 'Bearer $sessionToken',
            'Idempotency-Key': operationKey,
            'cache-control': 'no-store',
          },
          body: jsonEncode({
            'blogId': blogId,
            'title': title,
            'content': content,
            'labels': labels,
            'draft': false,
            if (sourceMediaAssetId != null && sourceMediaAssetId.isNotEmpty)
              'sourceMediaAssetId': sourceMediaAssetId,
          }),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An unstructured edge response cannot authorize a second route.
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (payload.isEmpty) {
        throw MainBloggerApiException(
          'Main returned an invalid publishing response.',
          statusCode: response.statusCode,
          publishStatus: 'unknown',
        );
      }
      return payload;
    }

    final failureStage = (payload['failureStage'] ?? '').toString();
    final hasNoDirectMediaDraft = sourceMediaAssetId == null || sourceMediaAssetId.isEmpty;
    final canUseDirectRoute = hasNoDirectMediaDraft &&
        ((response.statusCode == 429 && failureStage == 'hybrid_admission') ||
            (response.statusCode == 503 && failureStage == 'relay_unavailable'));
    // A prior direct operation must be resumed with its original key after an
    // app restart or lost response. Main's D1 ledger is the authority: only
    // these explicit direct-owned states can re-enter the direct path. A
    // hybrid Blogger-provider 429 is deliberately excluded so transport
    // switching can never bypass the shared provider quota.
    final canResumeDirectRoute = hasNoDirectMediaDraft &&
        payload['route'] == 'direct' &&
        ((response.statusCode == 409 &&
                const {'direct_admission', 'direct_provider_started'}
                    .contains(failureStage)) ||
            (response.statusCode == 429 && failureStage == 'provider'));
    if (canUseDirectRoute || canResumeDirectRoute) {
      try {
        if (_linkedGoogleSubject == null ||
            _linkedGoogleEmail == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          await getMe();
        }
        final subject = _linkedGoogleSubject;
        final email = _linkedGoogleEmail;
        if (subject == null ||
            email == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          throw const DirectBloggerPublishException(
            'The selected Blogger blog is not verified as belonging to the linked Google identity.',
          );
        }
        final admissionResponse = await _client
            .post(
              baseUri.resolve('/api/posts/direct-admit'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> admissionPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(admissionResponse.body);
          if (decoded is Map<String, dynamic>) admissionPayload = decoded;
        } on FormatException {
          // A non-JSON response cannot authorize a direct provider insert.
        }
        if (admissionResponse.statusCode < 200 ||
            admissionResponse.statusCode >= 300 ||
            admissionPayload['accepted'] != true) {
          throw MainBloggerApiException(
            (admissionPayload['error'] ?? 'Main did not admit the direct Blogger route.').toString(),
            statusCode: admissionResponse.statusCode,
            failureStage: 'direct_admission',
            publishStatus: (admissionPayload['publishStatus'] ?? 'failed').toString(),
          );
        }
        final publishMarker = (admissionPayload['publishMarker'] ?? '').toString();
        if (!RegExp(r'^tgpub_[A-Za-z0-9_-]{32}$').hasMatch(publishMarker)) {
          throw const MainBloggerApiException(
            'Main did not issue a valid direct publication marker. No Blogger post was inserted.',
            failureStage: 'direct_admission',
            publishStatus: 'failed',
          );
        }
        final directResult = await _directBloggerPublisher.publish(
          blogId: blogId,
          title: title,
          content: content,
          labels: labels,
          idempotencyKey: operationKey,
          publishMarker: publishMarker,
          expectedGoogleSubject: subject,
          expectedGoogleEmail: email,
          beforeInsert: () async {
            final claimResponse = await _client
                .post(
                  baseUri.resolve('/api/posts/direct-provider-claim'),
                  headers: {
                    'accept': 'application/json',
                    'content-type': 'application/json',
                    'authorization': 'Bearer $sessionToken',
                    'Idempotency-Key': operationKey,
                    'cache-control': 'no-store',
                  },
                  body: jsonEncode({
                    'blogId': blogId,
                    'idempotencyKey': operationKey,
                  }),
                )
                .timeout(const Duration(seconds: 12));
            Map<String, dynamic> claimPayload = <String, dynamic>{};
            try {
              final decoded = jsonDecode(claimResponse.body);
              if (decoded is Map<String, dynamic>) claimPayload = decoded;
            } on FormatException {
              // A non-JSON claim response must stop the provider insert.
            }
            if (claimResponse.statusCode < 200 ||
                claimResponse.statusCode >= 300 ||
                claimPayload['claimed'] != true) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(attemptId)) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(pendingProviderFailureAttemptId)) {
        throw MainBloggerApiException(
          'The saved Blogger rejection is missing its exact provider-attempt identity. Resume safely without creating another post.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
      // Replay a definitive provider rejection receipt before asking Main to
      // resume the same operation. This closes the lost-acknowledgement gap
      // without releasing an ambiguous provider-started claim.
      try {
        final receipt = await _client
            .post(
              baseUri.resolve('/api/posts/direct-provider-failure'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
                'providerStatus': pendingProviderFailureStatus,
                'providerErrorCode': 'provider_rejected',
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> receiptPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(receipt.body);
          if (decoded is Map<String, dynamic>) receiptPayload = decoded;
        } on FormatException {
          // An unreadable receipt cannot release the provider-started claim.
        }
        if (receipt.statusCode < 200 ||
            receipt.statusCode >= 300 ||
            receiptPayload['recorded'] != true) {
          throw MainBloggerApiException(
            (receiptPayload['error'] ?? 'Main has not durably acknowledged the Blogger provider rejection.').toString(),
            statusCode: receipt.statusCode,
            failureStage: 'direct_provider_failure_receipt',
            publishStatus: 'unknown',
            providerStatus: pendingProviderFailureStatus,
          );
        }
        // Clear the persisted receipt before any fresh provider claim can be
        // attempted. Otherwise an old 429 could be replayed against a newer
        // provider-started attempt after a later timeout.
        await onProviderFailureReceiptRecovered?.call();
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw MainBloggerApiException(
          'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
    }
    final response = await _client
        .post(
          baseUri.resolve('/api/posts'),
          headers: {
            'accept': 'application/json',
            'content-type': 'application/json',
            'authorization': 'Bearer $sessionToken',
            'Idempotency-Key': operationKey,
            'cache-control': 'no-store',
          },
          body: jsonEncode({
            'blogId': blogId,
            'title': title,
            'content': content,
            'labels': labels,
            'draft': false,
            if (sourceMediaAssetId != null && sourceMediaAssetId.isNotEmpty)
              'sourceMediaAssetId': sourceMediaAssetId,
          }),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An unstructured edge response cannot authorize a second route.
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (payload.isEmpty) {
        throw MainBloggerApiException(
          'Main returned an invalid publishing response.',
          statusCode: response.statusCode,
          publishStatus: 'unknown',
        );
      }
      return payload;
    }

    final failureStage = (payload['failureStage'] ?? '').toString();
    final hasNoDirectMediaDraft = sourceMediaAssetId == null || sourceMediaAssetId.isEmpty;
    final canUseDirectRoute = hasNoDirectMediaDraft &&
        ((response.statusCode == 429 && failureStage == 'hybrid_admission') ||
            (response.statusCode == 503 && failureStage == 'relay_unavailable'));
    // A prior direct operation must be resumed with its original key after an
    // app restart or lost response. Main's D1 ledger is the authority: only
    // these explicit direct-owned states can re-enter the direct path. A
    // hybrid Blogger-provider 429 is deliberately excluded so transport
    // switching can never bypass the shared provider quota.
    final canResumeDirectRoute = hasNoDirectMediaDraft &&
        payload['route'] == 'direct' &&
        ((response.statusCode == 409 &&
                const {'direct_admission', 'direct_provider_started'}
                    .contains(failureStage)) ||
            (response.statusCode == 429 && failureStage == 'provider'));
    if (canUseDirectRoute || canResumeDirectRoute) {
      try {
        if (_linkedGoogleSubject == null ||
            _linkedGoogleEmail == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          await getMe();
        }
        final subject = _linkedGoogleSubject;
        final email = _linkedGoogleEmail;
        if (subject == null ||
            email == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          throw const DirectBloggerPublishException(
            'The selected Blogger blog is not verified as belonging to the linked Google identity.',
          );
        }
        final admissionResponse = await _client
            .post(
              baseUri.resolve('/api/posts/direct-admit'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> admissionPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(admissionResponse.body);
          if (decoded is Map<String, dynamic>) admissionPayload = decoded;
        } on FormatException {
          // A non-JSON response cannot authorize a direct provider insert.
        }
        if (admissionResponse.statusCode < 200 ||
            admissionResponse.statusCode >= 300 ||
            admissionPayload['accepted'] != true) {
          throw MainBloggerApiException(
            (admissionPayload['error'] ?? 'Main did not admit the direct Blogger route.').toString(),
            statusCode: admissionResponse.statusCode,
            failureStage: 'direct_admission',
            publishStatus: (admissionPayload['publishStatus'] ?? 'failed').toString(),
          );
        }
        final publishMarker = (admissionPayload['publishMarker'] ?? '').toString();
        if (!RegExp(r'^tgpub_[A-Za-z0-9_-]{32}$').hasMatch(publishMarker)) {
          throw const MainBloggerApiException(
            'Main did not issue a valid direct publication marker. No Blogger post was inserted.',
            failureStage: 'direct_admission',
            publishStatus: 'failed',
          );
        }
        final directResult = await _directBloggerPublisher.publish(
          blogId: blogId,
          title: title,
          content: content,
          labels: labels,
          idempotencyKey: operationKey,
          publishMarker: publishMarker,
          expectedGoogleSubject: subject,
          expectedGoogleEmail: email,
          beforeInsert: () async {
            final claimResponse = await _client
                .post(
                  baseUri.resolve('/api/posts/direct-provider-claim'),
                  headers: {
                    'accept': 'application/json',
                    'content-type': 'application/json',
                    'authorization': 'Bearer $sessionToken',
                    'Idempotency-Key': operationKey,
                    'cache-control': 'no-store',
                  },
                  body: jsonEncode({
                    'blogId': blogId,
                    'idempotencyKey': operationKey,
                  }),
                )
                .timeout(const Duration(seconds: 12));
            Map<String, dynamic> claimPayload = <String, dynamic>{};
            try {
              final decoded = jsonDecode(claimResponse.body);
              if (decoded is Map<String, dynamic>) claimPayload = decoded;
            } on FormatException {
              // A non-JSON claim response must stop the provider insert.
            }
            if (claimResponse.statusCode < 200 ||
                claimResponse.statusCode >= 300 ||
                claimPayload['claimed'] != true) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(pendingProviderFailureAttemptId)) {
        throw MainBloggerApiException(
          'The saved Blogger rejection is missing its exact provider-attempt identity. Resume safely without creating another post.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
      // Replay a definitive provider rejection receipt before asking Main to
      // resume the same operation. This closes the lost-acknowledgement gap
      // without releasing an ambiguous provider-started claim.
      try {
        final receipt = await _client
            .post(
              baseUri.resolve('/api/posts/direct-provider-failure'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
                'providerStatus': pendingProviderFailureStatus,
                'providerAttemptId': pendingProviderFailureAttemptId,
                'providerErrorCode': 'provider_rejected',
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> receiptPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(receipt.body);
          if (decoded is Map<String, dynamic>) receiptPayload = decoded;
        } on FormatException {
          // An unreadable receipt cannot release the provider-started claim.
        }
        if (receipt.statusCode == 409 &&
            receiptPayload['code'] == 'PUBLICATION_ALREADY_SUCCEEDED' &&
            receiptPayload['receipt'] is Map) {
          await onProviderFailureReceiptRecovered?.call();
          return {
            'post': Map<String, dynamic>.from(receiptPayload['receipt'] as Map),
            'publishStatus': 'succeeded',
            'route': 'direct',
            'duplicate': true,
            'reconciliationStatus': 'succeeded',
          };
        }
        if (receipt.statusCode == 409 &&
            receiptPayload['code'] == 'PROVIDER_ATTEMPT_MISMATCH') {
          // Main confirms this saved rejection belongs to an older provider
          // claim. Clear only the stale local receipt, then resume the same
          // operation; the current provider claim still fences any new insert.
          await onProviderFailureReceiptRecovered?.call();
        } else if (receipt.statusCode < 200 ||
            receipt.statusCode >= 300 ||
            receiptPayload['recorded'] != true) {
          throw MainBloggerApiException(
            (receiptPayload['error'] ?? 'Main has not durably acknowledged the Blogger provider rejection.').toString(),
            statusCode: receipt.statusCode,
            failureStage: 'direct_provider_failure_receipt',
            publishStatus: 'unknown',
            providerStatus: pendingProviderFailureStatus,
            providerAttemptId: pendingProviderFailureAttemptId,
          );
        } else {
          // Clear the persisted receipt before any fresh provider claim can be
          // attempted. Main has durably recorded this exact attempt's rejection.
          await onProviderFailureReceiptRecovered?.call();
        }
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw MainBloggerApiException(
          'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
          providerAttemptId: pendingProviderFailureAttemptId,
        );
      }
    }
    final response = await _client
        .post(
          baseUri.resolve('/api/posts'),
          headers: {
            'accept': 'application/json',
            'content-type': 'application/json',
            'authorization': 'Bearer $sessionToken',
            'Idempotency-Key': operationKey,
            'cache-control': 'no-store',
          },
          body: jsonEncode({
            'blogId': blogId,
            'title': title,
            'content': content,
            'labels': labels,
            'draft': false,
            if (sourceMediaAssetId != null && sourceMediaAssetId.isNotEmpty)
              'sourceMediaAssetId': sourceMediaAssetId,
          }),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An unstructured edge response cannot authorize a second route.
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (payload.isEmpty) {
        throw MainBloggerApiException(
          'Main returned an invalid publishing response.',
          statusCode: response.statusCode,
          publishStatus: 'unknown',
        );
      }
      return payload;
    }

    final failureStage = (payload['failureStage'] ?? '').toString();
    final hasNoDirectMediaDraft = sourceMediaAssetId == null || sourceMediaAssetId.isEmpty;
    final canUseDirectRoute = hasNoDirectMediaDraft &&
        ((response.statusCode == 429 && failureStage == 'hybrid_admission') ||
            (response.statusCode == 503 && failureStage == 'relay_unavailable'));
    // A prior direct operation must be resumed with its original key after an
    // app restart or lost response. Main's D1 ledger is the authority: only
    // these explicit direct-owned states can re-enter the direct path. A
    // hybrid Blogger-provider 429 is deliberately excluded so transport
    // switching can never bypass the shared provider quota.
    final canResumeDirectRoute = hasNoDirectMediaDraft &&
        payload['route'] == 'direct' &&
        ((response.statusCode == 409 &&
                const {'direct_admission', 'direct_provider_started'}
                    .contains(failureStage)) ||
            (response.statusCode == 429 && failureStage == 'provider'));
    if (canUseDirectRoute || canResumeDirectRoute) {
      try {
        if (_linkedGoogleSubject == null ||
            _linkedGoogleEmail == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          await getMe();
        }
        final subject = _linkedGoogleSubject;
        final email = _linkedGoogleEmail;
        if (subject == null ||
            email == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          throw const DirectBloggerPublishException(
            'The selected Blogger blog is not verified as belonging to the linked Google identity.',
          );
        }
        final admissionResponse = await _client
            .post(
              baseUri.resolve('/api/posts/direct-admit'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> admissionPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(admissionResponse.body);
          if (decoded is Map<String, dynamic>) admissionPayload = decoded;
        } on FormatException {
          // A non-JSON response cannot authorize a direct provider insert.
        }
        if (admissionResponse.statusCode < 200 ||
            admissionResponse.statusCode >= 300 ||
            admissionPayload['accepted'] != true) {
          throw MainBloggerApiException(
            (admissionPayload['error'] ?? 'Main did not admit the direct Blogger route.').toString(),
            statusCode: admissionResponse.statusCode,
            failureStage: 'direct_admission',
            publishStatus: (admissionPayload['publishStatus'] ?? 'failed').toString(),
          );
        }
        final publishMarker = (admissionPayload['publishMarker'] ?? '').toString();
        if (!RegExp(r'^tgpub_[A-Za-z0-9_-]{32}$').hasMatch(publishMarker)) {
          throw const MainBloggerApiException(
            'Main did not issue a valid direct publication marker. No Blogger post was inserted.',
            failureStage: 'direct_admission',
            publishStatus: 'failed',
          );
        }
        String? directProviderAttemptId;
        final directResult = await _directBloggerPublisher.publish(
          blogId: blogId,
          title: title,
          content: content,
          labels: labels,
          idempotencyKey: operationKey,
          publishMarker: publishMarker,
          expectedGoogleSubject: subject,
          expectedGoogleEmail: email,
          beforeInsert: () async {
            final claimResponse = await _client
                .post(
                  baseUri.resolve('/api/posts/direct-provider-claim'),
                  headers: {
                    'accept': 'application/json',
                    'content-type': 'application/json',
                    'authorization': 'Bearer $sessionToken',
                    'Idempotency-Key': operationKey,
                    'cache-control': 'no-store',
                  },
                  body: jsonEncode({
                    'blogId': blogId,
                    'idempotencyKey': operationKey,
                  }),
                )
                .timeout(const Duration(seconds: 12));
            Map<String, dynamic> claimPayload = <String, dynamic>{};
            try {
              final decoded = jsonDecode(claimResponse.body);
              if (decoded is Map<String, dynamic>) claimPayload = decoded;
            } on FormatException {
              // A non-JSON claim response must stop the provider insert.
            }
            final attemptId = (claimPayload['providerAttemptId'] ?? '').toString();
            if (claimResponse.statusCode < 200 ||
                claimResponse.statusCode >= 300 ||
                claimPayload['claimed'] != true ||
                !RegExp(r'^[A-Za-z0-9_-]{32,64}$').hasMatch(attemptId)) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            directProviderAttemptId = attemptId;
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            final attemptId = directProviderAttemptId;
            if (attemptId == null) {
              throw MainBloggerApiException(
                'The definitive Blogger rejection has no matching Main provider claim identity.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
                providerAttemptId: attemptId,
              );
            }
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerAttemptId': attemptId,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                  providerAttemptId: attemptId,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
                providerAttemptId: attemptId,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(pendingProviderFailureAttemptId)) {
        throw MainBloggerApiException(
          'The saved Blogger rejection is missing its exact provider-attempt identity. Resume safely without creating another post.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
      // Replay a definitive provider rejection receipt before asking Main to
      // resume the same operation. This closes the lost-acknowledgement gap
      // without releasing an ambiguous provider-started claim.
      try {
        final receipt = await _client
            .post(
              baseUri.resolve('/api/posts/direct-provider-failure'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
                'providerStatus': pendingProviderFailureStatus,
                'providerErrorCode': 'provider_rejected',
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> receiptPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(receipt.body);
          if (decoded is Map<String, dynamic>) receiptPayload = decoded;
        } on FormatException {
          // An unreadable receipt cannot release the provider-started claim.
        }
        if (receipt.statusCode < 200 ||
            receipt.statusCode >= 300 ||
            receiptPayload['recorded'] != true) {
          throw MainBloggerApiException(
            (receiptPayload['error'] ?? 'Main has not durably acknowledged the Blogger provider rejection.').toString(),
            statusCode: receipt.statusCode,
            failureStage: 'direct_provider_failure_receipt',
            publishStatus: 'unknown',
            providerStatus: pendingProviderFailureStatus,
          );
        }
        // Clear the persisted receipt before any fresh provider claim can be
        // attempted. Otherwise an old 429 could be replayed against a newer
        // provider-started attempt after a later timeout.
        await onProviderFailureReceiptRecovered?.call();
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw MainBloggerApiException(
          'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
    }
    final response = await _client
        .post(
          baseUri.resolve('/api/posts'),
          headers: {
            'accept': 'application/json',
            'content-type': 'application/json',
            'authorization': 'Bearer $sessionToken',
            'Idempotency-Key': operationKey,
            'cache-control': 'no-store',
          },
          body: jsonEncode({
            'blogId': blogId,
            'title': title,
            'content': content,
            'labels': labels,
            'draft': false,
            if (sourceMediaAssetId != null && sourceMediaAssetId.isNotEmpty)
              'sourceMediaAssetId': sourceMediaAssetId,
          }),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An unstructured edge response cannot authorize a second route.
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (payload.isEmpty) {
        throw MainBloggerApiException(
          'Main returned an invalid publishing response.',
          statusCode: response.statusCode,
          publishStatus: 'unknown',
        );
      }
      return payload;
    }

    final failureStage = (payload['failureStage'] ?? '').toString();
    final hasNoDirectMediaDraft = sourceMediaAssetId == null || sourceMediaAssetId.isEmpty;
    final canUseDirectRoute = hasNoDirectMediaDraft &&
        ((response.statusCode == 429 && failureStage == 'hybrid_admission') ||
            (response.statusCode == 503 && failureStage == 'relay_unavailable'));
    // A prior direct operation must be resumed with its original key after an
    // app restart or lost response. Main's D1 ledger is the authority: only
    // these explicit direct-owned states can re-enter the direct path. A
    // hybrid Blogger-provider 429 is deliberately excluded so transport
    // switching can never bypass the shared provider quota.
    final canResumeDirectRoute = hasNoDirectMediaDraft &&
        payload['route'] == 'direct' &&
        ((response.statusCode == 409 &&
                const {'direct_admission', 'direct_provider_started'}
                    .contains(failureStage)) ||
            (response.statusCode == 429 && failureStage == 'provider'));
    if (canUseDirectRoute || canResumeDirectRoute) {
      try {
        if (_linkedGoogleSubject == null ||
            _linkedGoogleEmail == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          await getMe();
        }
        final subject = _linkedGoogleSubject;
        final email = _linkedGoogleEmail;
        if (subject == null ||
            email == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          throw const DirectBloggerPublishException(
            'The selected Blogger blog is not verified as belonging to the linked Google identity.',
          );
        }
        final admissionResponse = await _client
            .post(
              baseUri.resolve('/api/posts/direct-admit'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> admissionPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(admissionResponse.body);
          if (decoded is Map<String, dynamic>) admissionPayload = decoded;
        } on FormatException {
          // A non-JSON response cannot authorize a direct provider insert.
        }
        if (admissionResponse.statusCode < 200 ||
            admissionResponse.statusCode >= 300 ||
            admissionPayload['accepted'] != true) {
          throw MainBloggerApiException(
            (admissionPayload['error'] ?? 'Main did not admit the direct Blogger route.').toString(),
            statusCode: admissionResponse.statusCode,
            failureStage: 'direct_admission',
            publishStatus: (admissionPayload['publishStatus'] ?? 'failed').toString(),
          );
        }
        final publishMarker = (admissionPayload['publishMarker'] ?? '').toString();
        if (!RegExp(r'^tgpub_[A-Za-z0-9_-]{32}$').hasMatch(publishMarker)) {
          throw const MainBloggerApiException(
            'Main did not issue a valid direct publication marker. No Blogger post was inserted.',
            failureStage: 'direct_admission',
            publishStatus: 'failed',
          );
        }
        final directResult = await _directBloggerPublisher.publish(
          blogId: blogId,
          title: title,
          content: content,
          labels: labels,
          idempotencyKey: operationKey,
          publishMarker: publishMarker,
          expectedGoogleSubject: subject,
          expectedGoogleEmail: email,
          beforeInsert: () async {
            final claimResponse = await _client
                .post(
                  baseUri.resolve('/api/posts/direct-provider-claim'),
                  headers: {
                    'accept': 'application/json',
                    'content-type': 'application/json',
                    'authorization': 'Bearer $sessionToken',
                    'Idempotency-Key': operationKey,
                    'cache-control': 'no-store',
                  },
                  body: jsonEncode({
                    'blogId': blogId,
                    'idempotencyKey': operationKey,
                  }),
                )
                .timeout(const Duration(seconds: 12));
            Map<String, dynamic> claimPayload = <String, dynamic>{};
            try {
              final decoded = jsonDecode(claimResponse.body);
              if (decoded is Map<String, dynamic>) claimPayload = decoded;
            } on FormatException {
              // A non-JSON claim response must stop the provider insert.
            }
            if (claimResponse.statusCode < 200 ||
                claimResponse.statusCode >= 300 ||
                claimPayload['claimed'] != true) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(attemptId)) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
).hasMatch(pendingProviderFailureAttemptId)) {
        throw MainBloggerApiException(
          'The saved Blogger rejection is missing its exact provider-attempt identity. Resume safely without creating another post.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
      // Replay a definitive provider rejection receipt before asking Main to
      // resume the same operation. This closes the lost-acknowledgement gap
      // without releasing an ambiguous provider-started claim.
      try {
        final receipt = await _client
            .post(
              baseUri.resolve('/api/posts/direct-provider-failure'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
                'providerStatus': pendingProviderFailureStatus,
                'providerErrorCode': 'provider_rejected',
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> receiptPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(receipt.body);
          if (decoded is Map<String, dynamic>) receiptPayload = decoded;
        } on FormatException {
          // An unreadable receipt cannot release the provider-started claim.
        }
        if (receipt.statusCode < 200 ||
            receipt.statusCode >= 300 ||
            receiptPayload['recorded'] != true) {
          throw MainBloggerApiException(
            (receiptPayload['error'] ?? 'Main has not durably acknowledged the Blogger provider rejection.').toString(),
            statusCode: receipt.statusCode,
            failureStage: 'direct_provider_failure_receipt',
            publishStatus: 'unknown',
            providerStatus: pendingProviderFailureStatus,
          );
        }
        // Clear the persisted receipt before any fresh provider claim can be
        // attempted. Otherwise an old 429 could be replayed against a newer
        // provider-started attempt after a later timeout.
        await onProviderFailureReceiptRecovered?.call();
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw MainBloggerApiException(
          'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
          failureStage: 'direct_provider_failure_receipt',
          publishStatus: 'unknown',
          providerStatus: pendingProviderFailureStatus,
        );
      }
    }
    final response = await _client
        .post(
          baseUri.resolve('/api/posts'),
          headers: {
            'accept': 'application/json',
            'content-type': 'application/json',
            'authorization': 'Bearer $sessionToken',
            'Idempotency-Key': operationKey,
            'cache-control': 'no-store',
          },
          body: jsonEncode({
            'blogId': blogId,
            'title': title,
            'content': content,
            'labels': labels,
            'draft': false,
            if (sourceMediaAssetId != null && sourceMediaAssetId.isNotEmpty)
              'sourceMediaAssetId': sourceMediaAssetId,
          }),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> payload = <String, dynamic>{};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An unstructured edge response cannot authorize a second route.
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (payload.isEmpty) {
        throw MainBloggerApiException(
          'Main returned an invalid publishing response.',
          statusCode: response.statusCode,
          publishStatus: 'unknown',
        );
      }
      return payload;
    }

    final failureStage = (payload['failureStage'] ?? '').toString();
    final hasNoDirectMediaDraft = sourceMediaAssetId == null || sourceMediaAssetId.isEmpty;
    final canUseDirectRoute = hasNoDirectMediaDraft &&
        ((response.statusCode == 429 && failureStage == 'hybrid_admission') ||
            (response.statusCode == 503 && failureStage == 'relay_unavailable'));
    // A prior direct operation must be resumed with its original key after an
    // app restart or lost response. Main's D1 ledger is the authority: only
    // these explicit direct-owned states can re-enter the direct path. A
    // hybrid Blogger-provider 429 is deliberately excluded so transport
    // switching can never bypass the shared provider quota.
    final canResumeDirectRoute = hasNoDirectMediaDraft &&
        payload['route'] == 'direct' &&
        ((response.statusCode == 409 &&
                const {'direct_admission', 'direct_provider_started'}
                    .contains(failureStage)) ||
            (response.statusCode == 429 && failureStage == 'provider'));
    if (canUseDirectRoute || canResumeDirectRoute) {
      try {
        if (_linkedGoogleSubject == null ||
            _linkedGoogleEmail == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          await getMe();
        }
        final subject = _linkedGoogleSubject;
        final email = _linkedGoogleEmail;
        if (subject == null ||
            email == null ||
            !_linkedBloggerBlogIds.contains(blogId)) {
          throw const DirectBloggerPublishException(
            'The selected Blogger blog is not verified as belonging to the linked Google identity.',
          );
        }
        final admissionResponse = await _client
            .post(
              baseUri.resolve('/api/posts/direct-admit'),
              headers: {
                'accept': 'application/json',
                'content-type': 'application/json',
                'authorization': 'Bearer $sessionToken',
                'Idempotency-Key': operationKey,
                'cache-control': 'no-store',
              },
              body: jsonEncode({
                'blogId': blogId,
                'idempotencyKey': operationKey,
              }),
            )
            .timeout(const Duration(seconds: 12));
        Map<String, dynamic> admissionPayload = <String, dynamic>{};
        try {
          final decoded = jsonDecode(admissionResponse.body);
          if (decoded is Map<String, dynamic>) admissionPayload = decoded;
        } on FormatException {
          // A non-JSON response cannot authorize a direct provider insert.
        }
        if (admissionResponse.statusCode < 200 ||
            admissionResponse.statusCode >= 300 ||
            admissionPayload['accepted'] != true) {
          throw MainBloggerApiException(
            (admissionPayload['error'] ?? 'Main did not admit the direct Blogger route.').toString(),
            statusCode: admissionResponse.statusCode,
            failureStage: 'direct_admission',
            publishStatus: (admissionPayload['publishStatus'] ?? 'failed').toString(),
          );
        }
        final publishMarker = (admissionPayload['publishMarker'] ?? '').toString();
        if (!RegExp(r'^tgpub_[A-Za-z0-9_-]{32}$').hasMatch(publishMarker)) {
          throw const MainBloggerApiException(
            'Main did not issue a valid direct publication marker. No Blogger post was inserted.',
            failureStage: 'direct_admission',
            publishStatus: 'failed',
          );
        }
        final directResult = await _directBloggerPublisher.publish(
          blogId: blogId,
          title: title,
          content: content,
          labels: labels,
          idempotencyKey: operationKey,
          publishMarker: publishMarker,
          expectedGoogleSubject: subject,
          expectedGoogleEmail: email,
          beforeInsert: () async {
            final claimResponse = await _client
                .post(
                  baseUri.resolve('/api/posts/direct-provider-claim'),
                  headers: {
                    'accept': 'application/json',
                    'content-type': 'application/json',
                    'authorization': 'Bearer $sessionToken',
                    'Idempotency-Key': operationKey,
                    'cache-control': 'no-store',
                  },
                  body: jsonEncode({
                    'blogId': blogId,
                    'idempotencyKey': operationKey,
                  }),
                )
                .timeout(const Duration(seconds: 12));
            Map<String, dynamic> claimPayload = <String, dynamic>{};
            try {
              final decoded = jsonDecode(claimResponse.body);
              if (decoded is Map<String, dynamic>) claimPayload = decoded;
            } on FormatException {
              // A non-JSON claim response must stop the provider insert.
            }
            if (claimResponse.statusCode < 200 ||
                claimResponse.statusCode >= 300 ||
                claimPayload['claimed'] != true) {
              throw MainBloggerApiException(
                (claimPayload['error'] ?? 'Main did not grant the direct Blogger provider claim.').toString(),
                statusCode: claimResponse.statusCode,
                failureStage: 'direct_provider_claim',
                publishStatus: (claimPayload['publishStatus'] ?? 'unknown').toString(),
              );
            }
            return true;
          },
          recordProviderFailure: (providerStatus) async {
            try {
              final failureResponse = await _client
                  .post(
                    baseUri.resolve('/api/posts/direct-provider-failure'),
                    headers: {
                      'accept': 'application/json',
                      'content-type': 'application/json',
                      'authorization': 'Bearer $sessionToken',
                      'Idempotency-Key': operationKey,
                      'cache-control': 'no-store',
                    },
                    body: jsonEncode({
                      'blogId': blogId,
                      'idempotencyKey': operationKey,
                      'providerStatus': providerStatus,
                      'providerErrorCode': 'provider_rejected',
                    }),
                  )
                  .timeout(const Duration(seconds: 12));
              Map<String, dynamic> failurePayload = <String, dynamic>{};
              try {
                final decoded = jsonDecode(failureResponse.body);
                if (decoded is Map<String, dynamic>) failurePayload = decoded;
              } on FormatException {
                // A malformed failure receipt leaves the Main attempt processing.
              }
              if (failureResponse.statusCode < 200 ||
                  failureResponse.statusCode >= 300 ||
                  failurePayload['recorded'] != true) {
                throw MainBloggerApiException(
                  (failurePayload['error'] ?? 'Main could not record the definitive Blogger provider rejection.').toString(),
                  statusCode: failureResponse.statusCode,
                  failureStage: 'direct_provider_failure_receipt',
                  publishStatus: 'unknown',
                  providerStatus: providerStatus,
                );
              }
            } on MainBloggerApiException {
              rethrow;
            } catch (_) {
              throw MainBloggerApiException(
                'Main has not acknowledged the definitive Blogger provider rejection. Resume with the same operation key.',
                failureStage: 'direct_provider_failure_receipt',
                publishStatus: 'unknown',
                providerStatus: providerStatus,
              );
            }
          },
        );
        final directPost = directResult['post'];
        final directPostId = directPost is Map ? (directPost['id'] ?? '').toString() : '';
        if (!RegExp(r'^[0-9]{5,30}$').hasMatch(directPostId)) {
          return {...directResult, 'reconciliationStatus': 'pending'};
        }
        try {
          final receipt = await _client
              .post(
                baseUri.resolve('/api/posts/direct-reconcile'),
                headers: {
                  'accept': 'application/json',
                  'content-type': 'application/json',
                  'authorization': 'Bearer $sessionToken',
                  'Idempotency-Key': operationKey,
                  'cache-control': 'no-store',
                },
                body: jsonEncode({
                  'blogId': blogId,
                  'postId': directPostId,
                  'idempotencyKey': operationKey,
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (receipt.statusCode >= 200 && receipt.statusCode < 300) {
            return {
              ...directResult,
              'reconciliationStatus': 'succeeded',
              'canonicalReceipt': jsonDecode(receipt.body),
            };
          }
        } catch (_) {
          // Blogger has already confirmed the direct post. Keep success visible;
          // Main's WebSub/feed reconciliation can complete the canonical receipt later.
        }
        return {...directResult, 'reconciliationStatus': 'pending'};
      } on DirectBloggerPublishException catch (error) {
        throw MainBloggerApiException(
          error.message,
          statusCode: error.statusCode,
          failureStage: 'direct',
          publishStatus: error.publishStatus,
        );
      } on MainBloggerApiException {
        rethrow;
      } catch (_) {
        throw const MainBloggerApiException(
          'Direct Blogger authorization could not be completed. Your hybrid attempt was not sent to Blogger.',
          failureStage: 'direct',
          publishStatus: 'failed',
        );
      }
    }
    throw MainBloggerApiException(
      (payload['error'] ?? 'Blogger publishing failed').toString(),
      statusCode: response.statusCode,
      failureStage: failureStage.isEmpty ? null : failureStage,
      publishStatus: (payload['publishStatus'] ?? '').toString().isEmpty
          ? null
          : (payload['publishStatus'] ?? '').toString(),
    );
  }

  /// Creates a Blogger draft and returns the Blogger editor/dashboard handoff.
  /// The actual binary upload must be completed in Blogger's native editor;
  /// this is especially important for Blogger-native video.
  Future<Map<String, dynamic>> prepareBloggerEditorUpload({
    required String blogId,
    required XFile file,
    String mediaType = 'video',
    String altText = '',
    String? idempotencyKey,
  }) async {
    final mime = mimeTypeForFile(file);
    final size = await file.length();
    if (mediaType == 'image' && !supportsBloggerEditorImage(size, mime)) {
      throw const MainBloggerApiException(
        'Blogger editor image uploads support JPEG, PNG, GIF, WebP or AVIF up to 15 MB.',
      );
    }
    if (mediaType == 'video' &&
        !const {'video/mp4', 'video/webm', 'video/ogg'}.contains(mime)) {
      throw const MainBloggerApiException(
        'Blogger editor video uploads support MP4, WebM or Ogg.',
      );
    }
    final filename = file.name.trim().isEmpty
        ? 'testagram-upload.${mime.split('/').last}'
        : file.name;
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final response = await _request(
      'POST',
      '/api/media/upload-session',
      body: {
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'mediaType': mediaType,
        'mimeType': mime,
        'filename': filename,
        'bytes': size,
        'altText': altText,
      },
    );
    return {...response, 'idempotencyKey': requestKey};
  }

  Future<Map<String, dynamic>> syncBloggerDraft({
    required String blogId,
    required String postId,
    String status = 'LIVE',
  }) =>
      _request(
        'POST',
        '/api/media/draft-sync',
        body: {'blogId': blogId, 'postId': postId, 'status': status},
      );

  /// Sends image bytes through Main's Gmail-to-Blogger Mail2Blogger path.
  /// Blogger remains the canonical binary store; this never uploads to a
  /// Testagram object store.
  Future<Map<String, dynamic>> uploadImage({
    required String blogId,
    required XFile file,
    String altText = '',
    String? idempotencyKey,
  }) async {
    final size = await file.length();
    if (size <= 0 || size > directMail2BloggerImageMaxBytes) {
      throw const MainBloggerApiException(
        'Direct Gmail-to-Blogger delivery supports images up to 3 MB. Larger images use the Blogger editor.',
      );
    }
    final mime = mimeTypeForFile(file);
    if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
      throw const MainBloggerApiException('Direct Blogger image ingestion supports JPEG, PNG and GIF only.');
    }
    final requestKey = idempotencyKey ?? newIdempotencyKey();
    final filename = file.name.trim().isEmpty ? 'testagram-upload.${mime.split('/').last}' : file.name;
    final bytes = await file.readAsBytes();

    Future<http.Response> send({bool forceRefresh = false}) async {
      final token = await getAccessToken(forceRefresh: forceRefresh);
      if (token == null || token.isEmpty) {
        throw const MainBloggerApiException('Sign in to Testagram again.');
      }
      final request = http.MultipartRequest(
        'POST',
        baseUri.resolve('/api/media/upload'),
      );
      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });
      request.fields.addAll({
        'blogId': blogId,
        'idempotencyKey': requestKey,
        'altText': altText,
      });
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
      final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
      return http.Response.fromStream(streamed);
    }

    var response = await send();
    if (response.statusCode == 401) response = await send(forceRefresh: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'Main could not send the image to Blogger.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw MainBloggerApiException(message, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return {...decoded, 'idempotencyKey': requestKey};
    } catch (_) {
      throw const MainBloggerApiException('Main returned an invalid Blogger image-upload response.');
    }
  }

  Future<Map<String, dynamic>> getUploadStatus(String idempotencyKey) =>
      _request(
        'GET',
        '/api/media/upload-status',
        query: {'key': idempotencyKey},
      );

  Future<Map<String, dynamic>> getOwnedMedia({String? blogId}) =>
      _request(
        'GET',
        '/api/media',
        query: {if (blogId != null && blogId.isNotEmpty) 'blogId': blogId},
      );

  /// Main-owned 24-hour Stories. Public media references remain on the
  /// member's Blogger origin and are resolved through Main's media boundary.
  Future<Map<String, dynamic>> getStories({int limit = 80}) {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Story limit must be between 1 and 100');
    }
    return _request('GET', '/api/stories', query: {'limit': '$limit'});
  }

  Future<Map<String, dynamic>> createStory({
    String body = '',
    String audience = 'public',
    String? mediaAssetId,
  }) {
    final text = body.trim();
    if (text.length > 2000 || (text.isEmpty && (mediaAssetId == null || mediaAssetId.isEmpty))) {
      throw ArgumentError('A Story needs text or verified media, with text limited to 2,000 characters.');
    }
    if (!const {'public', 'followers'}.contains(audience)) {
      throw ArgumentError.value(audience, 'audience');
    }
    if (mediaAssetId != null && mediaAssetId.isNotEmpty &&
        !RegExp(r'^med_[A-Za-z0-9_-]{12,80}$').hasMatch(mediaAssetId)) {
      throw ArgumentError.value(mediaAssetId, 'mediaAssetId');
    }
    if (audience == 'followers' && mediaAssetId != null && mediaAssetId.isNotEmpty) {
      throw ArgumentError('Followers-only Stories cannot attach publicly reachable Blogger media.');
    }
    return _request('POST', '/api/stories', body: {
      if (text.isNotEmpty) 'body': text,
      'audience': audience,
      if (mediaAssetId != null && mediaAssetId.isNotEmpty) 'mediaAssetId': mediaAssetId,
    });
  }

  Future<Map<String, dynamic>> recordStoryView(String storyId) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(storyId, 'storyId');
    return _request('POST', '/api/stories/view', body: {'storyId': id});
  }

  Future<Map<String, dynamic>> reactToStory({
    required String storyId,
    required String reaction,
  }) {
    final id = storyId.trim();
    if (id.isEmpty || id.length > 128 ||
        !const {'heart', 'clap', 'laugh', 'fire'}.contains(reaction)) {
      throw ArgumentError('Choose a valid Story and reaction.');
    }
    return _request('POST', '/api/stories/reaction', body: {
      'storyId': id,
      'reaction': reaction,
    });
  }

  Future<Map<String, dynamic>> deleteStory(String storyId) {
    final id = storyId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(storyId, 'storyId');
    }
    return _request('DELETE', '/api/stories/${Uri.encodeComponent(id)}');
  }


  /// Searches the same Main-owned people, Blogger posts, communities, questions,
  /// pages, media and hashtags used by the Blueski web application.
  Future<Map<String, dynamic>> search(String query) =>
      _request(
        'GET',
        '/api/search',
        query: {'q': query.trim()},
      );

  Future<Map<String, dynamic>> _typedSocialRequest(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on TestagramApiException catch (error) {
      throw MainBloggerApiException(error.message, statusCode: error.statusCode);
    } on StateError {
      throw const MainBloggerApiException('Sign in to Testagram again.');
    } on FormatException {
      throw const MainBloggerApiException('Main returned an invalid JSON response.');
    }
  }

  @override
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  }) =>
      _typedSocialRequest(() => _api.getPublicVideos(
        maxResults: maxResults,
        startIndex: startIndex,
      ));

  @override
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey) =>
      _typedSocialRequest(() => _api.resolvePublicBloggerVideo(postKey));

  @override
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys) {
    final keys = postKeys.map((key) => key.trim())
        .where((key) => key.isNotEmpty && key.length <= 2048)
        .toSet().take(100).toList();
    if (keys.isEmpty) {
      return Future.value({'reactions': <String, dynamic>{},
        'comments': <String, dynamic>{}, 'reposts': <String, dynamic>{}});
    }
    return _typedSocialRequest(() => _api.getFeedEngagement(keys));
  }

  @override
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked}) =>
      _typedSocialRequest(() => _api.setPostLiked(postKey, liked: liked));

  @override
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted}) =>
      _typedSocialRequest(() => _api.setPostReposted(postKey, reposted: reposted));

  @override
  Future<Map<String, dynamic>> listPostComments(String postKey) =>
      _typedSocialRequest(() => _api.getPostComments(postKey));

  @override
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  }) =>
      _typedSocialRequest(() => _api.createPostComment(
            postKey,
            body,
            idempotencyKey: idempotencyKey,
          ));

  /// Public topic discovery shared by the web Explore surface.
  Future<Map<String, dynamic>> getPublicTopics() =>
      _request('GET', '/api/public/topics', authenticated: false);

  /// Main-ranked member suggestions; privacy and block filtering stay server-side.
  Future<Map<String, dynamic>> getSuggestedMembers() =>
      _request('GET', '/api/members/suggested');

  /// Search public member cards for the signed-in member's mute controls.
  Future<Map<String, dynamic>> searchMembers(String query) {
    final value = query.trim();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(query, 'query', 'Member search must contain 2–80 characters.');
    }
    return _request('GET', '/api/members', query: {'q': value});
  }

  /// Read the authenticated member's private muted-account and keyword lists.
  Future<Map<String, dynamic>> getMutePreferences() =>
      _request('GET', '/api/mutes');

  Future<Map<String, dynamic>> setMutedMember({
    required String userId,
    required bool muted,
  }) {
    final id = userId.trim();
    if (id.isEmpty || id.length > 128) throw ArgumentError.value(userId, 'userId');
    return _request(muted ? 'POST' : 'DELETE', '/api/mutes', body: {'userId': id});
  }

  Future<Map<String, dynamic>> setMutedKeyword({
    required String keyword,
    required bool muted,
  }) {
    final value = keyword.trim().toLowerCase();
    if (value.length < 2 || value.length > 80) {
      throw ArgumentError.value(keyword, 'keyword', 'Muted keywords must contain 2–80 characters.');
    }
    return _request(
      muted ? 'POST' : 'DELETE',
      '/api/mutes/keywords',
      body: {'keyword': value},
    );
  }


  /// Reads metadata-only direct-message inbox. Message bodies are never returned.
  Future<Map<String, dynamic>> getMessageInbox() =>
      _request('GET', '/api/messages');

  /// Reads metadata-only history for one participant. Main marks incoming
  /// messages and matching notifications read; body content is excluded.
  Future<Map<String, dynamic>> getMessageThread(String userId) =>
      _request('GET', '/api/messages', query: {'with': userId});

  /// Authenticated, privacy-filtered notification inbox.
  Future<Map<String, dynamic>> getNotifications() =>
      _request('GET', '/api/notifications');

  Future<Map<String, dynamic>> markNotificationRead(String notificationId) =>
      _request(
        'POST',
        '/api/notifications/read',
        body: {'notificationId': notificationId},
      );


  Map<String, dynamic> _mapMainKnowledgeQuestion(Map row) {
    final rawTopics = (row['topics'] ?? '').toString();
    final topics = rawTopics.split(',').map((value) => value.trim())
        .where((value) => value.isNotEmpty).take(8).map((name) {
      final slug = name.toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((part) => part.isNotEmpty)
          .join('-');
      return <String, dynamic>{'name': name, 'slug': slug};
    }).toList();
    return <String, dynamic>{
      'id': row['id'],
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'status': 'open',
      'answers_count': row['answers'] ?? 0,
      'upvotes': row['upvotes'] ?? 0,
      'created_at': row['created_at'],
      'topics': topics,
      'author': <String, dynamic>{
        'id': row['user_id'],
        'username': row['username'] ?? 'member',
        'display_name': row['display_name'] ?? 'Testagram member',
        'avatar_url': row['avatar_url'],
      },
    };
  }

  Map<String, dynamic> _mapMainKnowledgeAnswer(Map row) => <String, dynamic>{
    'id': row['id'],
    'body': row['body'] ?? '',
    'accepted': row['accepted'] == true || row['accepted'] == 1,
    'featured': row['featured'] == true || row['featured'] == 1,
    'score': row['score'] ?? 0,
    'created_at': row['created_at'],
    'author': <String, dynamic>{
      'id': row['user_id'],
      'username': row['username'] ?? 'member',
      'display_name': row['display_name'] ?? 'Testagram member',
      'avatar_url': row['avatar_url'],
    },
  };

  /// Quora-inspired knowledge screens use canonical Main Worker records.
  @override
  Future<Map<String, dynamic>> getKnowledgeTopics({
    String? query,
    int limit = 30,
    String? after,
  }) async {
    final response = await _request('GET', '/api/topics', query: {
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    });
    final raw = response['topics'];
    final items = raw is List
        ? raw.whereType<Map>().take(limit.clamp(1, 100).toInt()).map((entry) {
            final topic = Map<String, dynamic>.from(entry);
            return <String, dynamic>{
              'slug': topic['key'] ?? '',
              'name': topic['name'] ?? '',
              'mentions_count': topic['count'] ?? 0,
              'is_following': topic['following'] == true,
            };
          }).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items, 'has_more': false, 'next_cursor': ''},
    };
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug) async {
    final response = await getKnowledgeTopics(query: slug, limit: 100);
    final data = response['data'];
    final items = data is Map && data['items'] is List ? data['items'] as List : const [];
    final matches = items.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        .where((item) => item['slug'] == slug ||
            item['name'].toString().toLowerCase() == slug.replaceAll('-', ' ').toLowerCase())
        .toList();
    if (matches.isEmpty) throw StateError('Topic not found.');
    return <String, dynamic>{'data': matches.first};
  }

  @override
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('POST', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug) async {
    final topicResponse = await getKnowledgeTopic(slug);
    final topic = topicResponse['data'];
    final name = topic is Map ? (topic['name'] ?? slug).toString() : slug;
    return _request('DELETE', '/api/topics/follow', body: {'topic': name});
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  }) async {
    final response = await _request('GET', '/api/questions', query: {
      'limit': limit.clamp(1, 50).toString(),
      'sort': status == 'unanswered' ? 'unanswered' : 'popular',
      if (mine) 'mine': 'true',
      if (following) 'following': 'true',
      if (topicsFollowing) 'topicsFollowing': 'true',
      if (topicSlug != null && topicSlug.isNotEmpty) 'topic': topicSlug.replaceAll('-', ' '),
      if (before != null && before.isNotEmpty) 'cursor': before,
    });
    final raw = response['questions'];
    final items = raw is List
        ? raw.whereType<Map>().map(_mapMainKnowledgeQuestion).toList()
        : <Map<String, dynamic>>[];
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': items,
        'has_more': response['hasMore'] == true,
        'next_cursor': response['nextCursor'] ?? '',
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  }) async {
    if (visibility != 'public') {
      throw StateError('Standalone restricted questions are not supported. Ask inside a private community to restrict access.');
    }
    final response = await _request(
      'POST',
      '/api/questions',
      body: {
        'title': title,
        'body': body,
        'topics': topicSlugs.take(8).map((slug) => slug.replaceAll('-', ' ')).join(','),
      },
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    return <String, dynamic>{'data': response['question'] ?? response};
  }

  @override
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId) async {
    final questionResponse = await _request('GET', '/api/questions', query: {
      'questionId': questionId,
      'limit': '1',
    });
    final questions = questionResponse['questions'];
    if (questions is! List || questions.isEmpty || questions.first is! Map) {
      throw StateError('Question not found or no longer visible.');
    }
    final question = Map<String, dynamic>.from(questions.first as Map);
    final answerResponse = await _request('GET', '/api/answers', query: {'questionId': questionId});
    final rawAnswers = answerResponse['answers'];
    final answers = rawAnswers is List
        ? rawAnswers.whereType<Map>().map(_mapMainKnowledgeAnswer).toList()
        : <Map<String, dynamic>>[];
    var viewerId = '';
    try {
      final me = await getMe();
      final user = me['user'];
      if (user is Map) viewerId = (user['id'] ?? '').toString();
    } catch (_) {
      // Public reads remain available when optional viewer lookup fails.
    }
    if (answers.isNotEmpty) {
      try {
        final citations = await _api.listAnswerCitations(
          answers.map((answer) => (answer['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        );
        final grouped = citations['citationsByAnswer'];
        if (grouped is Map) {
          for (final answer in answers) {
            final rows = grouped[answer['id']];
            answer['citations'] = rows is List ? rows : <dynamic>[];
          }
        }
      } catch (_) {
        for (final answer in answers) {
          answer['citations'] = <dynamic>[];
        }
      }
    }
    for (var i = 0; i < answers.length; i++) {
      final original = rawAnswers is List && i < rawAnswers.length && rawAnswers[i] is Map
          ? Map<String, dynamic>.from(rawAnswers[i] as Map)
          : <String, dynamic>{};
      answers[i]['can_manage_citations'] = viewerId.isNotEmpty && original['user_id'] == viewerId;
    }
    final mapped = _mapMainKnowledgeQuestion(question);
    mapped['answers'] = answers;
    mapped['viewer_id'] = viewerId;
    mapped['can_accept_answer'] = viewerId.isNotEmpty && question['user_id'] == viewerId;
    return <String, dynamic>{'data': mapped};
  }

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  }) =>
      _request(
        'POST',
        '/api/answers',
        body: {'questionId': questionId, 'body': body},
        extraHeaders: {'Idempotency-Key': idempotencyKey},
      );

  @override
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  }) =>
      _request('POST', '/api/answers/accept', body: {'answerId': answerId});

  @override
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  }) =>
      _api.createAnswerCitation(
        answerId: answerId,
        url: url,
        title: title,
        sourceName: sourceName,
        excerpt: excerpt,
      );

  @override
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  }) =>
      _api.deleteAnswerCitation(answerId: answerId, citationId: citationId);

  Future<Map<String, dynamic>> getCustomFeeds() =>
      _request('GET', '/api/custom-feeds');

  Future<Map<String, dynamic>> createCustomFeed({
    required String name,
    String description = '',
    String visibility = 'public',
    Map<String, dynamic> rules = const {},
  }) =>
      _request('POST', '/api/custom-feeds', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'rules': rules,
      });

  Future<Map<String, dynamic>> followCustomFeed({
    required String feedId,
    required bool following,
  }) =>
      _request(
        following ? 'POST' : 'DELETE',
        '/api/custom-feeds/${Uri.encodeComponent(feedId)}/follow',
        body: const {},
      );

  /// Shared Lists and Starter Packs are canonical Main-owned curation records.
  Future<Map<String, dynamic>> getCuration() =>
      _request('GET', '/api/curation');

  Future<Map<String, dynamic>> createCurationList({
    required String name,
    String description = '',
    String visibility = 'private',
  }) =>
      _request('POST', '/api/lists', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'public' ? 'public' : 'private',
      });

  Future<Map<String, dynamic>> deleteCurationList(String listId) =>
      _request('DELETE', '/api/lists/${Uri.encodeComponent(listId)}');

  Future<Map<String, dynamic>> setCurationListMember({
    required String listId,
    required String userId,
    required bool included,
  }) =>
      _request(
        included ? 'POST' : 'DELETE',
        '/api/lists/${Uri.encodeComponent(listId)}/members',
        body: {'userId': userId},
      );

  Future<Map<String, dynamic>> createCurationStarterPack({
    required String name,
    String description = '',
    String visibility = 'public',
    required List<String> memberIds,
    List<String> feedIds = const [],
  }) =>
      _request('POST', '/api/starter-packs', body: {
        'name': name.trim(),
        'description': description.trim(),
        'visibility': visibility == 'private' ? 'private' : 'public',
        'memberIds': memberIds,
        'feedIds': feedIds.take(3).toList(),
      });

  Future<Map<String, dynamic>> followCurationStarterPack(String packId) =>
      _request(
        'POST',
        '/api/starter-packs/${Uri.encodeComponent(packId)}/follow',
        body: const {},
      );

  Future<Map<String, dynamic>> deleteCurationStarterPack(String packId) =>
      _request('DELETE', '/api/starter-packs/${Uri.encodeComponent(packId)}');

  static String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.ogg')) return 'video/ogg';
    return 'video/mp4';
  }

  void close() => _api.close();
}
