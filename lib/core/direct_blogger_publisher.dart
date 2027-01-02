import 'dart:convert';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// Short-lived credentials used only for a direct Blogger request. Never persist.
class DirectBloggerCredentials {
  const DirectBloggerCredentials({
    required this.accessToken,
    required this.googleSubject,
    required this.googleEmail,
  });

  final String accessToken;
  final String googleSubject;
  final String googleEmail;
}

abstract interface class DirectBloggerIdentityProvider {
  Future<DirectBloggerCredentials> authorize({
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required String googleServerClientId,
  });
}

class GoogleSignInDirectBloggerIdentityProvider
    implements DirectBloggerIdentityProvider {
  GoogleSignInDirectBloggerIdentityProvider({http.Client? client})
      : _client = client ?? http.Client();

  static const String _clientIdPattern = r'^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$';
  static const List<String> bloggerScopes = [
    'https://www.googleapis.com/auth/blogger',
  ];

  static final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  static Future<void>? _initialization;
  static String? _initializedServerClientId;
  final http.Client _client;

  Future<void> _initialize(String serverClientId) {
    final normalized = serverClientId.trim();
    if (!RegExp(_clientIdPattern).hasMatch(normalized)) {
      throw const DirectBloggerPublishException(
        'Main did not provide a valid public Google OAuth client ID for direct Blogger publishing.',
      );
    }
    final pending = _initialization;
    if (pending != null) {
      if (_initializedServerClientId != normalized) {
        throw const DirectBloggerPublishException(
          'The Google OAuth client configuration changed during this app session. Restart the app before publishing.',
        );
      }
      return pending;
    }
    _initializedServerClientId = normalized;
    final initialization = _googleSignIn.initialize(serverClientId: normalized);
    _initialization = initialization.catchError((Object error) {
      _initialization = null;
      _initializedServerClientId = null;
      throw error;
    });
    return _initialization!;
  }

  @override
  Future<DirectBloggerCredentials> authorize({
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required String googleServerClientId,
  }) async {
    await _initialize(googleServerClientId);
    if (!_googleSignIn.supportsAuthenticate()) {
      throw const DirectBloggerPublishException(
        'Direct Google authorization is not supported on this device.',
      );
    }
    final account = await _googleSignIn.authenticate();
    final authentication = account.authentication;
    final idToken = authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const DirectBloggerPublishException(
        'Google did not return a verifiable identity token.',
      );
    }

    final tokenInfoUri = Uri.https(
      'oauth2.googleapis.com',
      '/tokeninfo',
      {'id_token': idToken},
    );
    final tokenInfoResponse = await _client
        .get(tokenInfoUri, headers: const {'accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (tokenInfoResponse.statusCode != 200) {
      throw const DirectBloggerPublishException(
        'Google could not verify the direct Blogger identity.',
      );
    }
    final claims = jsonDecode(tokenInfoResponse.body);
    if (claims is! Map<String, dynamic>) {
      throw const DirectBloggerPublishException(
        'Google returned an invalid identity response.',
      );
    }
    final subject = (claims['sub'] ?? '').toString();
    final email = (claims['email'] ?? '').toString().trim().toLowerCase();
    final audience = (claims['aud'] ?? '').toString();
    final verified = claims['email_verified'] == true ||
        claims['email_verified']?.toString().toLowerCase() == 'true';
    final expiry = int.tryParse((claims['exp'] ?? '').toString()) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (subject.isEmpty ||
        subject != expectedGoogleSubject ||
        subject != account.id ||
        email.isEmpty ||
        email != expectedGoogleEmail.trim().toLowerCase() ||
        email != account.email.trim().toLowerCase() ||
        !verified ||
        audience != googleServerClientId.trim() ||
        expiry <= now) {
      throw const DirectBloggerPublishException(
        'The selected Google account does not match the linked Blogger identity.',
      );
    }

    final authorization =
        await account.authorizationClient.authorizeScopes(bloggerScopes);
    final accessToken = authorization.accessToken;
    if (accessToken.isEmpty) {
      throw const DirectBloggerPublishException(
        'Google did not grant the Blogger publishing permission.',
      );
    }
    return DirectBloggerCredentials(
      accessToken: accessToken,
      googleSubject: subject,
      googleEmail: email,
    );
  }
}

class DirectBloggerPublishException implements Exception {
  const DirectBloggerPublishException(
    this.message, {
    this.statusCode,
    this.publishStatus = 'failed',
  });

  final String message;
  final int? statusCode;
  final String publishStatus;

  @override
  String toString() => message;
}

class DirectBloggerPublisher {
  DirectBloggerPublisher({
    DirectBloggerIdentityProvider? identityProvider,
    http.Client? client,
  })  : _identityProvider =
            identityProvider ?? GoogleSignInDirectBloggerIdentityProvider(client: client),
        _client = client ?? http.Client();

  final DirectBloggerIdentityProvider _identityProvider;
  final http.Client _client;

  Future<Map<String, dynamic>> publish({
    required String blogId,
    required String title,
    required String content,
    required List<String> labels,
    required String idempotencyKey,
    required String publishMarker,
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required String googleServerClientId,
    required Future<bool> Function() beforeInsert,
    required Future<void> Function(int statusCode) recordProviderFailure,
  }) async {
    if (!RegExp(r'^[0-9]{5,30}$').hasMatch(blogId) ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(idempotencyKey) ||
        title.trim().isEmpty ||
        title.length > 300 ||
        content.trim().isEmpty ||
        content.length > 100000 ||
        labels.length > 19 ||
        !RegExp(_clientIdPattern).hasMatch(googleServerClientId.trim()) ||
        !RegExp(r'^tgpub_[a-f0-9]{32}$').hasMatch(publishMarker) ||
        labels.any((label) => label.trim().isEmpty || label.length > 100)) {
      throw const DirectBloggerPublishException(
        'The direct Blogger post is outside the supported publishing limits.',
      );
    }

    final credentials = await _identityProvider.authorize(
      expectedGoogleSubject: expectedGoogleSubject,
      expectedGoogleEmail: expectedGoogleEmail,
      googleServerClientId: googleServerClientId,
    );
    final matches = await _findExistingPosts(
      blogId: blogId,
      accessToken: credentials.accessToken,
      idempotencyKey: idempotencyKey,
      publishMarker: publishMarker,
    );
    if (matches.length > 1) {
      throw const DirectBloggerPublishException(
        'Multiple Blogger posts carry this operation key. Publishing was stopped to prevent another duplicate.',
        statusCode: 409,
      );
    }
    if (matches.length == 1) {
      return {
        'post': matches.single,
        'publishStatus': 'succeeded',
        'route': 'direct',
        'duplicate': true,
      };
    }

    if (!await beforeInsert()) {
      throw const DirectBloggerPublishException(
        'Main did not grant the one-time provider insert claim. No Blogger post was inserted.',
        statusCode: 409,
        publishStatus: 'unknown',
      );
    }

    final uri = Uri.https(
      'www.googleapis.com',
      '/blogger/v3/blogs/$blogId/posts',
    );
    final customMetaData = jsonEncode({
      'blueskiPublishKey': idempotencyKey,
      'blueskiPublisher': 'blueski-direct-v1',
    });
    late final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'authorization': 'Bearer ${credentials.accessToken}',
              'accept': 'application/json',
              'content-type': 'application/json',
              'cache-control': 'no-store',
            },
            body: jsonEncode({
              'kind': 'blogger#post',
              'blog': {'id': blogId},
              'title': title.trim(),
              'content': content,
              'labels': [...labels, publishMarker],
              'customMetaData': customMetaData,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on Exception {
      throw const DirectBloggerPublishException(
        'The direct Blogger insert outcome is unknown. Retry only with the same operation key.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // A provider 4xx rejection is definitive even when Blogger returns an
      // empty or non-JSON body. Record it before returning so Main can safely
      // reopen the same operation after a shared provider quota window resets.
      // Timeouts, 408 and 5xx remain ambiguous and must never release the claim.
      final definitiveProviderRejection = response.statusCode >= 400 &&
          response.statusCode < 500 &&
          response.statusCode != 408;
      if (definitiveProviderRejection) {
        await recordProviderFailure(response.statusCode);
      }
      throw DirectBloggerPublishException(
        'Direct Blogger publishing was not confirmed. Retry only with the same operation key.',
        statusCode: definitiveProviderRejection ? response.statusCode : 502,
        publishStatus: definitiveProviderRejection ? 'failed' : 'unknown',
      );
    }
    final payload = _decodeResponse(response);
    final post = Map<String, dynamic>.from(payload);
    if ((post['id'] ?? '').toString().isEmpty ||
        (post['url'] ?? '').toString().isEmpty) {
      throw const DirectBloggerPublishException(
        'Blogger returned an incomplete post receipt. Reconcile the same operation key before retrying.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    return {
      'post': post,
      'publishStatus': 'succeeded',
      'route': 'direct',
      'duplicate': false,
    };
  }

  Future<List<Map<String, dynamic>>> _findExistingPosts({
    required String blogId,
    required String accessToken,
    required String idempotencyKey,
    required String publishMarker,
  }) async {
    var pageToken = '';
    final matches = <Map<String, dynamic>>[];
    for (var page = 0; page < 100; page++) {
      final query = <String, dynamic>{
        'maxResults': '100',
        'fetchBodies': 'false',
        'status': ['LIVE', 'DRAFT', 'SCHEDULED'],
        'labels': publishMarker,
        if (pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = Uri.https(
        'www.googleapis.com',
        '/blogger/v3/blogs/$blogId/posts',
        query,
      );
      late final http.Response response;
      try {
        response = await _client
            .get(
              uri,
              headers: {
                'authorization': 'Bearer $accessToken',
                'accept': 'application/json',
                'cache-control': 'no-store',
              },
            )
            .timeout(const Duration(seconds: 12));
      } on Exception {
        throw const DirectBloggerPublishException(
          'Blogger duplicate preflight could not be completed. No new post was inserted; retry with the same operation key.',
          statusCode: 503,
          publishStatus: 'failed',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final uncertain = response.statusCode == 408 || response.statusCode >= 500;
        throw DirectBloggerPublishException(
          response.statusCode == 429
              ? 'Blogger is rate limited. The direct route shares the same Blogger quota.'
              : 'Blogger duplicate preflight could not be completed.',
          statusCode: response.statusCode,
          publishStatus: uncertain ? 'unknown' : 'failed',
        );
      }
      final payload = _decodeResponse(response);
      final items = payload['items'];
      if (items is List) {
        for (final item in items) {
          if (item is! Map) continue;
          final post = Map<String, dynamic>.from(item);
          if ((post['blog'] is Map) &&
              (post['blog']['id'] ?? '').toString().isNotEmpty &&
              (post['blog']['id'] ?? '').toString() != blogId) {
            continue;
          }
          final rawLabels = post['labels'];
          final markerLabelMatch = rawLabels is List &&
              rawLabels.any((label) => label?.toString() == publishMarker);
          final rawMetadata = post['customMetaData'];
          var metadataMatch = false;
          if (rawMetadata is String) {
            try {
              final metadata = jsonDecode(rawMetadata);
              metadataMatch = metadata is Map &&
                  metadata['blueskiPublishKey'] == idempotencyKey;
            } on FormatException {
              // customMetaData is an optional compatibility hint; the
              // documented Blogger labels marker remains authoritative.
            }
          }
          if (markerLabelMatch || metadataMatch) matches.add(post);
        }
      }
      pageToken = (payload['nextPageToken'] ?? '').toString();
      if (pageToken.isEmpty) return matches;
    }
    throw const DirectBloggerPublishException(
      'Blogger duplicate preflight exceeded its safety bound; no new post was inserted.',
      statusCode: 502,
      publishStatus: 'unknown',
    );
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // The caller treats unreadable provider responses as unconfirmed.
    }
    throw DirectBloggerPublishException(
      'Blogger returned an unreadable response. Reconcile the same operation key before retrying.',
      statusCode: response.statusCode >= 200 && response.statusCode < 300
          ? 502
          : response.statusCode,
      publishStatus: 'unknown',
    );
  }
}
;
  static const List<String> bloggerScopes = [
    'https://www.googleapis.com/auth/blogger',
  ];

  static final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  static Future<void>? _initialization;
  final http.Client _client;

  Future<void> _initialize() {
    if (serverClientId.trim().isEmpty) {
      throw const DirectBloggerPublishException(
        'Direct Blogger publishing is not configured in this mobile build.',
      );
    }
    return _initialization ??= _googleSignIn.initialize(
      serverClientId: serverClientId,
    );
  }

  @override
  Future<DirectBloggerCredentials> authorize({
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
  }) async {
    await _initialize();
    if (!_googleSignIn.supportsAuthenticate()) {
      throw const DirectBloggerPublishException(
        'Direct Google authorization is not supported on this device.',
      );
    }
    final account = await _googleSignIn.authenticate();
    final authentication = account.authentication;
    final idToken = authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const DirectBloggerPublishException(
        'Google did not return a verifiable identity token.',
      );
    }

    final tokenInfoUri = Uri.https(
      'oauth2.googleapis.com',
      '/tokeninfo',
      {'id_token': idToken},
    );
    final tokenInfoResponse = await _client
        .get(tokenInfoUri, headers: const {'accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (tokenInfoResponse.statusCode != 200) {
      throw const DirectBloggerPublishException(
        'Google could not verify the direct Blogger identity.',
      );
    }
    final claims = jsonDecode(tokenInfoResponse.body);
    if (claims is! Map<String, dynamic>) {
      throw const DirectBloggerPublishException(
        'Google returned an invalid identity response.',
      );
    }
    final subject = (claims['sub'] ?? '').toString();
    final email = (claims['email'] ?? '').toString().trim().toLowerCase();
    final audience = (claims['aud'] ?? '').toString();
    final verified = claims['email_verified'] == true ||
        claims['email_verified']?.toString().toLowerCase() == 'true';
    final expiry = int.tryParse((claims['exp'] ?? '').toString()) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (subject.isEmpty ||
        subject != expectedGoogleSubject ||
        subject != account.id ||
        email.isEmpty ||
        email != expectedGoogleEmail.trim().toLowerCase() ||
        email != account.email.trim().toLowerCase() ||
        !verified ||
        audience != serverClientId ||
        expiry <= now) {
      throw const DirectBloggerPublishException(
        'The selected Google account does not match the linked Blogger identity.',
      );
    }

    final authorization =
        await account.authorizationClient.authorizeScopes(bloggerScopes);
    final accessToken = authorization.accessToken;
    if (accessToken.isEmpty) {
      throw const DirectBloggerPublishException(
        'Google did not grant the Blogger publishing permission.',
      );
    }
    return DirectBloggerCredentials(
      accessToken: accessToken,
      googleSubject: subject,
      googleEmail: email,
    );
  }
}

class DirectBloggerPublishException implements Exception {
  const DirectBloggerPublishException(
    this.message, {
    this.statusCode,
    this.publishStatus = 'failed',
  });

  final String message;
  final int? statusCode;
  final String publishStatus;

  @override
  String toString() => message;
}

class DirectBloggerPublisher {
  DirectBloggerPublisher({
    DirectBloggerIdentityProvider? identityProvider,
    http.Client? client,
  })  : _identityProvider =
            identityProvider ?? GoogleSignInDirectBloggerIdentityProvider(client: client),
        _client = client ?? http.Client();

  final DirectBloggerIdentityProvider _identityProvider;
  final http.Client _client;

  Future<Map<String, dynamic>> publish({
    required String blogId,
    required String title,
    required String content,
    required List<String> labels,
    required String idempotencyKey,
    required String publishMarker,
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required Future<bool> Function() beforeInsert,
    required Future<void> Function(int statusCode) recordProviderFailure,
  }) async {
    if (!RegExp(r'^[0-9]{5,30}$').hasMatch(blogId) ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(idempotencyKey) ||
        title.trim().isEmpty ||
        title.length > 300 ||
        content.trim().isEmpty ||
        content.length > 100000 ||
        labels.length > 19 ||
        !RegExp(r'^tgpub_[a-f0-9]{32}$').hasMatch(publishMarker) ||
        labels.any((label) => label.trim().isEmpty || label.length > 100)) {
      throw const DirectBloggerPublishException(
        'The direct Blogger post is outside the supported publishing limits.',
      );
    }

    final credentials = await _identityProvider.authorize(
      expectedGoogleSubject: expectedGoogleSubject,
      expectedGoogleEmail: expectedGoogleEmail,
    );
    final matches = await _findExistingPosts(
      blogId: blogId,
      accessToken: credentials.accessToken,
      idempotencyKey: idempotencyKey,
      publishMarker: publishMarker,
    );
    if (matches.length > 1) {
      throw const DirectBloggerPublishException(
        'Multiple Blogger posts carry this operation key. Publishing was stopped to prevent another duplicate.',
        statusCode: 409,
      );
    }
    if (matches.length == 1) {
      return {
        'post': matches.single,
        'publishStatus': 'succeeded',
        'route': 'direct',
        'duplicate': true,
      };
    }

    if (!await beforeInsert()) {
      throw const DirectBloggerPublishException(
        'Main did not grant the one-time provider insert claim. No Blogger post was inserted.',
        statusCode: 409,
        publishStatus: 'unknown',
      );
    }

    final uri = Uri.https(
      'www.googleapis.com',
      '/blogger/v3/blogs/$blogId/posts',
    );
    final customMetaData = jsonEncode({
      'blueskiPublishKey': idempotencyKey,
      'blueskiPublisher': 'blueski-direct-v1',
    });
    late final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'authorization': 'Bearer ${credentials.accessToken}',
              'accept': 'application/json',
              'content-type': 'application/json',
              'cache-control': 'no-store',
            },
            body: jsonEncode({
              'kind': 'blogger#post',
              'blog': {'id': blogId},
              'title': title.trim(),
              'content': content,
              'labels': [...labels, publishMarker],
              'customMetaData': customMetaData,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on Exception {
      throw const DirectBloggerPublishException(
        'The direct Blogger insert outcome is unknown. Retry only with the same operation key.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // A provider 4xx rejection is definitive even when Blogger returns an
      // empty or non-JSON body. Record it before returning so Main can safely
      // reopen the same operation after a shared provider quota window resets.
      // Timeouts, 408 and 5xx remain ambiguous and must never release the claim.
      final definitiveProviderRejection = response.statusCode >= 400 &&
          response.statusCode < 500 &&
          response.statusCode != 408;
      if (definitiveProviderRejection) {
        await recordProviderFailure(response.statusCode);
      }
      throw DirectBloggerPublishException(
        'Direct Blogger publishing was not confirmed. Retry only with the same operation key.',
        statusCode: definitiveProviderRejection ? response.statusCode : 502,
        publishStatus: definitiveProviderRejection ? 'failed' : 'unknown',
      );
    }
    final payload = _decodeResponse(response);
    final post = Map<String, dynamic>.from(payload);
    if ((post['id'] ?? '').toString().isEmpty ||
        (post['url'] ?? '').toString().isEmpty) {
      throw const DirectBloggerPublishException(
        'Blogger returned an incomplete post receipt. Reconcile the same operation key before retrying.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    return {
      'post': post,
      'publishStatus': 'succeeded',
      'route': 'direct',
      'duplicate': false,
    };
  }

  Future<List<Map<String, dynamic>>> _findExistingPosts({
    required String blogId,
    required String accessToken,
    required String idempotencyKey,
    required String publishMarker,
  }) async {
    var pageToken = '';
    final matches = <Map<String, dynamic>>[];
    for (var page = 0; page < 100; page++) {
      final query = <String, dynamic>{
        'maxResults': '100',
        'fetchBodies': 'false',
        'status': ['LIVE', 'DRAFT', 'SCHEDULED'],
        'labels': publishMarker,
        if (pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = Uri.https(
        'www.googleapis.com',
        '/blogger/v3/blogs/$blogId/posts',
        query,
      );
      late final http.Response response;
      try {
        response = await _client
            .get(
              uri,
              headers: {
                'authorization': 'Bearer $accessToken',
                'accept': 'application/json',
                'cache-control': 'no-store',
              },
            )
            .timeout(const Duration(seconds: 12));
      } on Exception {
        throw const DirectBloggerPublishException(
          'Blogger duplicate preflight could not be completed. No new post was inserted; retry with the same operation key.',
          statusCode: 503,
          publishStatus: 'failed',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final uncertain = response.statusCode == 408 || response.statusCode >= 500;
        throw DirectBloggerPublishException(
          response.statusCode == 429
              ? 'Blogger is rate limited. The direct route shares the same Blogger quota.'
              : 'Blogger duplicate preflight could not be completed.',
          statusCode: response.statusCode,
          publishStatus: uncertain ? 'unknown' : 'failed',
        );
      }
      final payload = _decodeResponse(response);
      final items = payload['items'];
      if (items is List) {
        for (final item in items) {
          if (item is! Map) continue;
          final post = Map<String, dynamic>.from(item);
          if ((post['blog'] is Map) &&
              (post['blog']['id'] ?? '').toString().isNotEmpty &&
              (post['blog']['id'] ?? '').toString() != blogId) {
            continue;
          }
          final rawLabels = post['labels'];
          final markerLabelMatch = rawLabels is List &&
              rawLabels.any((label) => label?.toString() == publishMarker);
          final rawMetadata = post['customMetaData'];
          var metadataMatch = false;
          if (rawMetadata is String) {
            try {
              final metadata = jsonDecode(rawMetadata);
              metadataMatch = metadata is Map &&
                  metadata['blueskiPublishKey'] == idempotencyKey;
            } on FormatException {
              // customMetaData is an optional compatibility hint; the
              // documented Blogger labels marker remains authoritative.
            }
          }
          if (markerLabelMatch || metadataMatch) matches.add(post);
        }
      }
      pageToken = (payload['nextPageToken'] ?? '').toString();
      if (pageToken.isEmpty) return matches;
    }
    throw const DirectBloggerPublishException(
      'Blogger duplicate preflight exceeded its safety bound; no new post was inserted.',
      statusCode: 502,
      publishStatus: 'unknown',
    );
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // The caller treats unreadable provider responses as unconfirmed.
    }
    throw DirectBloggerPublishException(
      'Blogger returned an unreadable response. Reconcile the same operation key before retrying.',
      statusCode: response.statusCode >= 200 && response.statusCode < 300
          ? 502
          : response.statusCode,
      publishStatus: 'unknown',
    );
  }
}
).hasMatch(publishMarker) ||
        labels.any((label) => label.trim().isEmpty || label.length > 100)) {
      throw const DirectBloggerPublishException(
        'The direct Blogger post is outside the supported publishing limits.',
      );
    }

    final credentials = await _identityProvider.authorize(
      expectedGoogleSubject: expectedGoogleSubject,
      expectedGoogleEmail: expectedGoogleEmail,
    );
    final matches = await _findExistingPosts(
      blogId: blogId,
      accessToken: credentials.accessToken,
      idempotencyKey: idempotencyKey,
      publishMarker: publishMarker,
    );
    if (matches.length > 1) {
      throw const DirectBloggerPublishException(
        'Multiple Blogger posts carry this operation key. Publishing was stopped to prevent another duplicate.',
        statusCode: 409,
      );
    }
    if (matches.length == 1) {
      return {
        'post': matches.single,
        'publishStatus': 'succeeded',
        'route': 'direct',
        'duplicate': true,
      };
    }

    if (!await beforeInsert()) {
      throw const DirectBloggerPublishException(
        'Main did not grant the one-time provider insert claim. No Blogger post was inserted.',
        statusCode: 409,
        publishStatus: 'unknown',
      );
    }

    final uri = Uri.https(
      'www.googleapis.com',
      '/blogger/v3/blogs/$blogId/posts',
    );
    final customMetaData = jsonEncode({
      'blueskiPublishKey': idempotencyKey,
      'blueskiPublisher': 'blueski-direct-v1',
    });
    late final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'authorization': 'Bearer ${credentials.accessToken}',
              'accept': 'application/json',
              'content-type': 'application/json',
              'cache-control': 'no-store',
            },
            body: jsonEncode({
              'kind': 'blogger#post',
              'blog': {'id': blogId},
              'title': title.trim(),
              'content': content,
              'labels': [...labels, publishMarker],
              'customMetaData': customMetaData,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on Exception {
      throw const DirectBloggerPublishException(
        'The direct Blogger insert outcome is unknown. Retry only with the same operation key.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // A provider 4xx rejection is definitive even when Blogger returns an
      // empty or non-JSON body. Record it before returning so Main can safely
      // reopen the same operation after a shared provider quota window resets.
      // Timeouts, 408 and 5xx remain ambiguous and must never release the claim.
      final definitiveProviderRejection = response.statusCode >= 400 &&
          response.statusCode < 500 &&
          response.statusCode != 408;
      if (definitiveProviderRejection) {
        await recordProviderFailure(response.statusCode);
      }
      throw DirectBloggerPublishException(
        'Direct Blogger publishing was not confirmed. Retry only with the same operation key.',
        statusCode: definitiveProviderRejection ? response.statusCode : 502,
        publishStatus: definitiveProviderRejection ? 'failed' : 'unknown',
      );
    }
    final payload = _decodeResponse(response);
    final post = Map<String, dynamic>.from(payload);
    if ((post['id'] ?? '').toString().isEmpty ||
        (post['url'] ?? '').toString().isEmpty) {
      throw const DirectBloggerPublishException(
        'Blogger returned an incomplete post receipt. Reconcile the same operation key before retrying.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    return {
      'post': post,
      'publishStatus': 'succeeded',
      'route': 'direct',
      'duplicate': false,
    };
  }

  Future<List<Map<String, dynamic>>> _findExistingPosts({
    required String blogId,
    required String accessToken,
    required String idempotencyKey,
    required String publishMarker,
  }) async {
    var pageToken = '';
    final matches = <Map<String, dynamic>>[];
    for (var page = 0; page < 100; page++) {
      final query = <String, dynamic>{
        'maxResults': '100',
        'fetchBodies': 'false',
        'status': ['LIVE', 'DRAFT', 'SCHEDULED'],
        'labels': publishMarker,
        if (pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = Uri.https(
        'www.googleapis.com',
        '/blogger/v3/blogs/$blogId/posts',
        query,
      );
      late final http.Response response;
      try {
        response = await _client
            .get(
              uri,
              headers: {
                'authorization': 'Bearer $accessToken',
                'accept': 'application/json',
                'cache-control': 'no-store',
              },
            )
            .timeout(const Duration(seconds: 12));
      } on Exception {
        throw const DirectBloggerPublishException(
          'Blogger duplicate preflight could not be completed. No new post was inserted; retry with the same operation key.',
          statusCode: 503,
          publishStatus: 'failed',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final uncertain = response.statusCode == 408 || response.statusCode >= 500;
        throw DirectBloggerPublishException(
          response.statusCode == 429
              ? 'Blogger is rate limited. The direct route shares the same Blogger quota.'
              : 'Blogger duplicate preflight could not be completed.',
          statusCode: response.statusCode,
          publishStatus: uncertain ? 'unknown' : 'failed',
        );
      }
      final payload = _decodeResponse(response);
      final items = payload['items'];
      if (items is List) {
        for (final item in items) {
          if (item is! Map) continue;
          final post = Map<String, dynamic>.from(item);
          if ((post['blog'] is Map) &&
              (post['blog']['id'] ?? '').toString().isNotEmpty &&
              (post['blog']['id'] ?? '').toString() != blogId) {
            continue;
          }
          final rawLabels = post['labels'];
          final markerLabelMatch = rawLabels is List &&
              rawLabels.any((label) => label?.toString() == publishMarker);
          final rawMetadata = post['customMetaData'];
          var metadataMatch = false;
          if (rawMetadata is String) {
            try {
              final metadata = jsonDecode(rawMetadata);
              metadataMatch = metadata is Map &&
                  metadata['blueskiPublishKey'] == idempotencyKey;
            } on FormatException {
              // customMetaData is an optional compatibility hint; the
              // documented Blogger labels marker remains authoritative.
            }
          }
          if (markerLabelMatch || metadataMatch) matches.add(post);
        }
      }
      pageToken = (payload['nextPageToken'] ?? '').toString();
      if (pageToken.isEmpty) return matches;
    }
    throw const DirectBloggerPublishException(
      'Blogger duplicate preflight exceeded its safety bound; no new post was inserted.',
      statusCode: 502,
      publishStatus: 'unknown',
    );
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // The caller treats unreadable provider responses as unconfirmed.
    }
    throw DirectBloggerPublishException(
      'Blogger returned an unreadable response. Reconcile the same operation key before retrying.',
      statusCode: response.statusCode >= 200 && response.statusCode < 300
          ? 502
          : response.statusCode,
      publishStatus: 'unknown',
    );
  }
}
;
  static const List<String> bloggerScopes = [
    'https://www.googleapis.com/auth/blogger',
  ];

  static final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  static Future<void>? _initialization;
  final http.Client _client;

  Future<void> _initialize() {
    if (serverClientId.trim().isEmpty) {
      throw const DirectBloggerPublishException(
        'Direct Blogger publishing is not configured in this mobile build.',
      );
    }
    return _initialization ??= _googleSignIn.initialize(
      serverClientId: serverClientId,
    );
  }

  @override
  Future<DirectBloggerCredentials> authorize({
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
  }) async {
    await _initialize();
    if (!_googleSignIn.supportsAuthenticate()) {
      throw const DirectBloggerPublishException(
        'Direct Google authorization is not supported on this device.',
      );
    }
    final account = await _googleSignIn.authenticate();
    final authentication = account.authentication;
    final idToken = authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const DirectBloggerPublishException(
        'Google did not return a verifiable identity token.',
      );
    }

    final tokenInfoUri = Uri.https(
      'oauth2.googleapis.com',
      '/tokeninfo',
      {'id_token': idToken},
    );
    final tokenInfoResponse = await _client
        .get(tokenInfoUri, headers: const {'accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (tokenInfoResponse.statusCode != 200) {
      throw const DirectBloggerPublishException(
        'Google could not verify the direct Blogger identity.',
      );
    }
    final claims = jsonDecode(tokenInfoResponse.body);
    if (claims is! Map<String, dynamic>) {
      throw const DirectBloggerPublishException(
        'Google returned an invalid identity response.',
      );
    }
    final subject = (claims['sub'] ?? '').toString();
    final email = (claims['email'] ?? '').toString().trim().toLowerCase();
    final audience = (claims['aud'] ?? '').toString();
    final verified = claims['email_verified'] == true ||
        claims['email_verified']?.toString().toLowerCase() == 'true';
    final expiry = int.tryParse((claims['exp'] ?? '').toString()) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (subject.isEmpty ||
        subject != expectedGoogleSubject ||
        subject != account.id ||
        email.isEmpty ||
        email != expectedGoogleEmail.trim().toLowerCase() ||
        email != account.email.trim().toLowerCase() ||
        !verified ||
        audience != serverClientId ||
        expiry <= now) {
      throw const DirectBloggerPublishException(
        'The selected Google account does not match the linked Blogger identity.',
      );
    }

    final authorization =
        await account.authorizationClient.authorizeScopes(bloggerScopes);
    final accessToken = authorization.accessToken;
    if (accessToken.isEmpty) {
      throw const DirectBloggerPublishException(
        'Google did not grant the Blogger publishing permission.',
      );
    }
    return DirectBloggerCredentials(
      accessToken: accessToken,
      googleSubject: subject,
      googleEmail: email,
    );
  }
}

class DirectBloggerPublishException implements Exception {
  const DirectBloggerPublishException(
    this.message, {
    this.statusCode,
    this.publishStatus = 'failed',
  });

  final String message;
  final int? statusCode;
  final String publishStatus;

  @override
  String toString() => message;
}

class DirectBloggerPublisher {
  DirectBloggerPublisher({
    DirectBloggerIdentityProvider? identityProvider,
    http.Client? client,
  })  : _identityProvider =
            identityProvider ?? GoogleSignInDirectBloggerIdentityProvider(client: client),
        _client = client ?? http.Client();

  final DirectBloggerIdentityProvider _identityProvider;
  final http.Client _client;

  Future<Map<String, dynamic>> publish({
    required String blogId,
    required String title,
    required String content,
    required List<String> labels,
    required String idempotencyKey,
    required String publishMarker,
    required String expectedGoogleSubject,
    required String expectedGoogleEmail,
    required Future<bool> Function() beforeInsert,
    required Future<void> Function(int statusCode) recordProviderFailure,
  }) async {
    if (!RegExp(r'^[0-9]{5,30}$').hasMatch(blogId) ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(idempotencyKey) ||
        title.trim().isEmpty ||
        title.length > 300 ||
        content.trim().isEmpty ||
        content.length > 100000 ||
        labels.length > 19 ||
        !RegExp(r'^tgpub_[a-f0-9]{32}$').hasMatch(publishMarker) ||
        labels.any((label) => label.trim().isEmpty || label.length > 100)) {
      throw const DirectBloggerPublishException(
        'The direct Blogger post is outside the supported publishing limits.',
      );
    }

    final credentials = await _identityProvider.authorize(
      expectedGoogleSubject: expectedGoogleSubject,
      expectedGoogleEmail: expectedGoogleEmail,
    );
    final matches = await _findExistingPosts(
      blogId: blogId,
      accessToken: credentials.accessToken,
      idempotencyKey: idempotencyKey,
      publishMarker: publishMarker,
    );
    if (matches.length > 1) {
      throw const DirectBloggerPublishException(
        'Multiple Blogger posts carry this operation key. Publishing was stopped to prevent another duplicate.',
        statusCode: 409,
      );
    }
    if (matches.length == 1) {
      return {
        'post': matches.single,
        'publishStatus': 'succeeded',
        'route': 'direct',
        'duplicate': true,
      };
    }

    if (!await beforeInsert()) {
      throw const DirectBloggerPublishException(
        'Main did not grant the one-time provider insert claim. No Blogger post was inserted.',
        statusCode: 409,
        publishStatus: 'unknown',
      );
    }

    final uri = Uri.https(
      'www.googleapis.com',
      '/blogger/v3/blogs/$blogId/posts',
    );
    final customMetaData = jsonEncode({
      'blueskiPublishKey': idempotencyKey,
      'blueskiPublisher': 'blueski-direct-v1',
    });
    late final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'authorization': 'Bearer ${credentials.accessToken}',
              'accept': 'application/json',
              'content-type': 'application/json',
              'cache-control': 'no-store',
            },
            body: jsonEncode({
              'kind': 'blogger#post',
              'blog': {'id': blogId},
              'title': title.trim(),
              'content': content,
              'labels': [...labels, publishMarker],
              'customMetaData': customMetaData,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } on Exception {
      throw const DirectBloggerPublishException(
        'The direct Blogger insert outcome is unknown. Retry only with the same operation key.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // A provider 4xx rejection is definitive even when Blogger returns an
      // empty or non-JSON body. Record it before returning so Main can safely
      // reopen the same operation after a shared provider quota window resets.
      // Timeouts, 408 and 5xx remain ambiguous and must never release the claim.
      final definitiveProviderRejection = response.statusCode >= 400 &&
          response.statusCode < 500 &&
          response.statusCode != 408;
      if (definitiveProviderRejection) {
        await recordProviderFailure(response.statusCode);
      }
      throw DirectBloggerPublishException(
        'Direct Blogger publishing was not confirmed. Retry only with the same operation key.',
        statusCode: definitiveProviderRejection ? response.statusCode : 502,
        publishStatus: definitiveProviderRejection ? 'failed' : 'unknown',
      );
    }
    final payload = _decodeResponse(response);
    final post = Map<String, dynamic>.from(payload);
    if ((post['id'] ?? '').toString().isEmpty ||
        (post['url'] ?? '').toString().isEmpty) {
      throw const DirectBloggerPublishException(
        'Blogger returned an incomplete post receipt. Reconcile the same operation key before retrying.',
        statusCode: 502,
        publishStatus: 'unknown',
      );
    }
    return {
      'post': post,
      'publishStatus': 'succeeded',
      'route': 'direct',
      'duplicate': false,
    };
  }

  Future<List<Map<String, dynamic>>> _findExistingPosts({
    required String blogId,
    required String accessToken,
    required String idempotencyKey,
    required String publishMarker,
  }) async {
    var pageToken = '';
    final matches = <Map<String, dynamic>>[];
    for (var page = 0; page < 100; page++) {
      final query = <String, dynamic>{
        'maxResults': '100',
        'fetchBodies': 'false',
        'status': ['LIVE', 'DRAFT', 'SCHEDULED'],
        'labels': publishMarker,
        if (pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = Uri.https(
        'www.googleapis.com',
        '/blogger/v3/blogs/$blogId/posts',
        query,
      );
      late final http.Response response;
      try {
        response = await _client
            .get(
              uri,
              headers: {
                'authorization': 'Bearer $accessToken',
                'accept': 'application/json',
                'cache-control': 'no-store',
              },
            )
            .timeout(const Duration(seconds: 12));
      } on Exception {
        throw const DirectBloggerPublishException(
          'Blogger duplicate preflight could not be completed. No new post was inserted; retry with the same operation key.',
          statusCode: 503,
          publishStatus: 'failed',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final uncertain = response.statusCode == 408 || response.statusCode >= 500;
        throw DirectBloggerPublishException(
          response.statusCode == 429
              ? 'Blogger is rate limited. The direct route shares the same Blogger quota.'
              : 'Blogger duplicate preflight could not be completed.',
          statusCode: response.statusCode,
          publishStatus: uncertain ? 'unknown' : 'failed',
        );
      }
      final payload = _decodeResponse(response);
      final items = payload['items'];
      if (items is List) {
        for (final item in items) {
          if (item is! Map) continue;
          final post = Map<String, dynamic>.from(item);
          if ((post['blog'] is Map) &&
              (post['blog']['id'] ?? '').toString().isNotEmpty &&
              (post['blog']['id'] ?? '').toString() != blogId) {
            continue;
          }
          final rawLabels = post['labels'];
          final markerLabelMatch = rawLabels is List &&
              rawLabels.any((label) => label?.toString() == publishMarker);
          final rawMetadata = post['customMetaData'];
          var metadataMatch = false;
          if (rawMetadata is String) {
            try {
              final metadata = jsonDecode(rawMetadata);
              metadataMatch = metadata is Map &&
                  metadata['blueskiPublishKey'] == idempotencyKey;
            } on FormatException {
              // customMetaData is an optional compatibility hint; the
              // documented Blogger labels marker remains authoritative.
            }
          }
          if (markerLabelMatch || metadataMatch) matches.add(post);
        }
      }
      pageToken = (payload['nextPageToken'] ?? '').toString();
      if (pageToken.isEmpty) return matches;
    }
    throw const DirectBloggerPublishException(
      'Blogger duplicate preflight exceeded its safety bound; no new post was inserted.',
      statusCode: 502,
      publishStatus: 'unknown',
    );
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // The caller treats unreadable provider responses as unconfirmed.
    }
    throw DirectBloggerPublishException(
      'Blogger returned an unreadable response. Reconcile the same operation key before retrying.',
      statusCode: response.statusCode >= 200 && response.statusCode < 300
          ? 502
          : response.statusCode,
      publishStatus: 'unknown',
    );
  }
}
