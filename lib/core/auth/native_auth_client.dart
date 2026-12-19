import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:crypto/crypto.dart' show sha256;
import 'package:url_launcher/url_launcher.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// UI-facing contract so auth screens and gates do not depend on a
/// particular transport implementation.
abstract interface class NativeAuthStorage {
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});
}

class FlutterNativeAuthStorage implements NativeAuthStorage {
  FlutterNativeAuthStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

abstract interface class NativeAuthSession {
  Future<void> signUp({
    required String email,
    required String username,
    String displayName = '',
    String termsVersion = '2026-11-28',
    String privacyVersion = '2026-11-28',
    required String password,
    required bool termsAccepted,
    required bool privacyAccepted,
    required bool ageConfirmed,
  });
  Future<void> resendVerification(String email);
  Future<void> verifyEmail(String token, {String? email});
  Future<Map<String, dynamic>> signIn({
    required String email,
    required String password,
  });
  Future<String?> accessToken({bool forceRefresh = false});
  Future<void> signOut();
  Future<void> requestPasswordReset(String email);
  Future<void> resetPassword({
    required String token,
    required String password,
  });
}

/// Testagram-owned authentication and rotating session client.
///
/// Only the refresh credential is persisted. Short-lived access tokens remain
/// in memory and are never written to browser local storage or preferences.
class NativeAuthClient implements NativeAuthSession {
  NativeAuthClient({
    required this.baseUri,
    NativeAuthStorage? storage,
    http.Client? httpClient,
  })  : _storage = storage ?? FlutterNativeAuthStorage(),
        _http = httpClient ?? http.Client();

  final Uri baseUri;
  final NativeAuthStorage _storage;
  final http.Client _http;

  static const _refreshKey = 'testagram.auth.refresh.v1';
  String? _accessToken;
  DateTime? _accessExpiresAt;
  Future<String?>? _refreshInFlight;
  bool _closed = false;

  Uri _endpoint(String action) {
    if (action == 'refresh') return baseUri.resolve('/api/mobile/auth/refresh');
    if (action == 'logout') return baseUri.resolve('/api/mobile/auth/logout');
    return baseUri.resolve('/api/auth/$action');
  }

  Future<Map<String, dynamic>> _post(
    String action, {
    Map<String, dynamic>? body,
  }) async {
    if (_closed) throw StateError('Authentication client is closed.');
    late final http.Response response;
    try {
      response = await _http
          .post(
            _endpoint(action),
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'X-Testagram-Client': 'mobile',
            },
            body: jsonEncode(body ?? const <String, dynamic>{}),
          )
          // The edge recovery path can spend up to 40 seconds resolving a
          // provider lifecycle operation, then up to 20 seconds confirming
          // authenticated PostgreSQL/application readiness. Keep the original
          // request alive long enough to receive the explicit ready marker;
          // this does not replay login credentials or change user intent.
          .timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw const NativeAuthException(
        'Testagram is taking longer than expected to respond. Wait a moment and retry.',
        code: 'API_ORIGIN_TIMEOUT',
      );
    } on http.ClientException {
      throw const NativeAuthException(
        'Testagram could not be reached. Check your connection and try again.',
        code: 'API_ORIGIN_UNAVAILABLE',
      );
    }

    // This distinct marker is emitted only after the edge has separately
    // confirmed the provider machine and authenticated PostgreSQL readiness.
    // Do not replay login here: keep the user's form intent in the UI and let
    // the user retry the same action once the ready signal is visible.
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready') {
      throw const NativeAuthException(
        'Testagram is awake and its application database is ready. Retry the action to continue.',
        statusCode: 503,
        code: 'API_ORIGIN_RETRY_READY',
      );
    }

    // A recovery marker means the edge tried to reach the origin but it was
    // unavailable while waking. Login creates a new session, so never replay
    // this POST automatically; let the user retry after the machine is ready.
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'attempted') {
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
      final wait = retryAfter != null && retryAfter > 0
          ? ' Wait about $retryAfter seconds, then retry.'
          : ' Wait a moment, then retry.';
      throw NativeAuthException(
        'Testagram is waking up.$wait',
        statusCode: 503,
        code: 'API_ORIGIN_WAKING',
      );
    }

    Map<String, dynamic> decoded;
    try {
      final value = jsonDecode(response.body);
      if (value is! Map<String, dynamic>) throw const FormatException();
      decoded = value;
    } catch (_) {
      throw const NativeAuthException(
        'Testagram returned an invalid authentication response.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300 ||
        decoded['ok'] != true) {
      final error = decoded['error'];
      final code = error is Map ? error['code']?.toString() : null;
      final message = error is Map ? error['message']?.toString() : null;
      throw NativeAuthException(
        message?.isNotEmpty == true
            ? message!
            : 'Authentication failed. Please try again.',
        statusCode: response.statusCode,
        code: code,
      );
    }
    return decoded;
  }

  Map<String, dynamic> _tokenData(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is! Map) {
      throw const NativeAuthException(
        'Testagram did not return a valid session.',
      );
    }
    final value = Map<String, dynamic>.from(data);
    final access = value['access_token'];
    final refresh = value['refresh_token'];
    final expires = value['expires_in'];
    if (access is! String || access.length < 32 ||
        refresh is! String || refresh.length < 40 ||
        expires is! int || expires < 60 || expires > 3600) {
      throw const NativeAuthException(
        'Testagram returned an incomplete or unsafe session.',
      );
    }
    return value;
  }

  Future<void> _persistSession(Map<String, dynamic> data) async {
    try {
      await _storage.write(key: _refreshKey, value: data['refresh_token'] as String);
    } catch (_) {
      try {
        await _storage.delete(key: _refreshKey);
      } catch (_) {}
      _clearMemory();
      throw const NativeAuthException(
        'Secure session storage is unavailable. Sign in again after restoring device storage.',
      );
    }
    _accessToken = data['access_token'] as String;
    _accessExpiresAt = DateTime.now().toUtc().add(
      Duration(seconds: data['expires_in'] as int),
    );
  }

  @override
  Future<void> signUp({
    required String email,
    required String username,
    String displayName = '',
    String termsVersion = '2026-11-28',
    String privacyVersion = '2026-11-28',
    required String password,
    required bool termsAccepted,
    required bool privacyAccepted,
    required bool ageConfirmed,
  }) async {
    await _post('signup', body: {
      'email': email.trim().toLowerCase(),
      'username': username.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase(),
      'display_name': displayName.trim(),
      'terms_version': termsVersion,
      'privacy_version': privacyVersion,
      'password': password,
      'terms_accepted': termsAccepted,
      'privacy_accepted': privacyAccepted,
      'age_confirmed': ageConfirmed,
    });
  }

  @override
  Future<void> resendVerification(String email) async {
    await _post('resend-verification', body: {'email': email.trim().toLowerCase()});
  }

  @override
  Future<void> verifyEmail(String token, {String? email}) async {
    await _post('verify-email', body: {
      'token': token,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim().toLowerCase(),
    });
  }

  @override
  Future<Map<String, dynamic>> signIn({
    required String email,
    required String password,
  }) async {
    final response = await _post('login', body: {
      'email': email.trim().toLowerCase(),
      'password': password,
    });
    final data = _tokenData(response);
    await _persistSession(data);
    return data;
  }

  @override
  Future<String?> accessToken({bool forceRefresh = false}) async {
    if (forceRefresh) {
      _accessToken = null;
      _accessExpiresAt = null;
    }
    final expiry = _accessExpiresAt;
    if (!forceRefresh &&
        _accessToken != null &&
        expiry != null &&
        expiry.isAfter(DateTime.now().toUtc().add(const Duration(seconds: 60)))) {
      return _accessToken;
    }
    return _refreshInFlight ??= _refresh().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<String?> _refresh() async {
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh == null || refresh.isEmpty) {
      _clearMemory();
      return null;
    }
    try {
      final response = await _post('refresh', body: {'refresh_token': refresh});
      final data = _tokenData(response);
      // Persist the rotated refresh token before exposing its access token.
      await _persistSession(data);
      return _accessToken;
    } on NativeAuthException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        await _storage.delete(key: _refreshKey);
        _clearMemory();
        return null;
      }
      rethrow;
    }
  }

  Future<void> _revokeWithBearer(String action, String token) async {
    final response = await _http
        .post(
          _endpoint(action),
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: '{}',
        )
        // Sign-out is deliberately never replayed, but its first request must
        // remain alive while the edge wakes InstaBox and verifies readiness.
        .timeout(const Duration(seconds: 120));
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'ready') {
      throw const NativeAuthException(
        'Testagram is awake and ready. Retry signing out to finish revoking this session.',
        statusCode: 503,
        code: 'API_ORIGIN_RETRY_READY',
      );
    }
    if (response.statusCode == 503 &&
        response.headers['x-testagram-recovery'] == 'attempted') {
      throw const NativeAuthException(
        'Testagram is still waking up. Retry signing out when the service is available.',
        statusCode: 503,
        code: 'API_ORIGIN_WAKING',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw NativeAuthException(
        'Testagram could not confirm session revocation.',
        statusCode: response.statusCode,
        code: 'SESSION_REVOKE_FAILED',
      );
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['ok'] != true) {
        throw const FormatException();
      }
    } catch (_) {
      throw const NativeAuthException(
        'Testagram returned an invalid session-revocation response.',
        code: 'SESSION_REVOKE_FAILED',
      );
    }
  }

  Future<void> _revokeAndClear(String action) async {
    // Do not destroy the only retry credential when the Backend is unreachable.
    // A 401/403 means the server already considers this session unusable; all
    // other failures must be surfaced so the caller can retry revocation.
    final token = await accessToken();
    if (token != null) {
      try {
        await _revokeWithBearer(action, token);
      } on NativeAuthException catch (error) {
        if (error.statusCode != 401 && error.statusCode != 403) rethrow;
      }
    }
    _clearMemory();
    await _storage.delete(key: _refreshKey);
  }

  @override
  Future<void> signOut() => _revokeAndClear('logout');

  Future<void> signOutAll() => _revokeAndClear('logout-all');

  @override
  Future<void> requestPasswordReset(String email) async {
    await _post('forgot-password', body: {
      'email': email.trim().toLowerCase(),
    });
  }

  @override
  Future<void> resetPassword({
    required String token,
    required String password,
  }) async {
    await _post('reset-password', body: {
      'token': token,
      'password': password,
    });
    try {
      await _storage.delete(key: _refreshKey);
    } finally {
      _clearMemory();
    }
  }

  void _clearMemory() {
    _accessToken = null;
    _accessExpiresAt = null;
  }

  Future<void> clearSession() async {
    try {
      await _storage.delete(key: _refreshKey);
    } finally {
      _clearMemory();
    }
  }

  void close() {
    _closed = true;
    _clearMemory();
    _http.close();
  }
}

class NativeAuthException implements Exception {
  const NativeAuthException(
    this.message, {
    this.statusCode,
    this.code,
  });

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}


/// Main Worker's Google-OIDC mobile session client.
///
/// The app opens Google's consent/sign-in page in the system browser. Main
/// verifies the Google identity and returns a one-time PKCE-bound code to the
/// registered Testagram app link. Provider credentials never enter this app.
class MainMobileAuthClient implements NativeAuthSession {
  MainMobileAuthClient({
    required this.baseUri,
    NativeAuthStorage? storage,
    http.Client? httpClient,
  })  : _storage = storage ?? FlutterNativeAuthStorage(),
        _http = httpClient ?? http.Client();

  final Uri baseUri;
  final NativeAuthStorage _storage;
  final http.Client _http;

  static const _refreshKey = 'testagram.main.mobile.refresh.v1';
  static const _stateKey = 'testagram.main.mobile.oauth.state.v1';
  static const _verifierKey = 'testagram.main.mobile.oauth.verifier.v1';
  static const _redirectUri = 'testagram://oauth/callback';
  String? _accessToken;
  DateTime? _accessExpiresAt;
  Future<String?>? _refreshInFlight;
  bool _closed = false;

  String _randomToken([int length = 32]) {
    final random = Random.secure();
    final bytes = List<int>.generate(length, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  bool _isCallback(Uri uri) =>
      uri.scheme == 'testagram' && uri.host == 'oauth' && uri.path == '/callback';

  Future<void> completeInitialLink() async {
    if (_closed || kIsWeb) return;
    final uri = await AppLinks().getInitialLink();
    if (uri != null && _isCallback(uri)) await completeMobileOAuth(uri);
  }

  Future<Map<String, dynamic>> signInWithGoogle() async {
    if (_closed) throw StateError('Authentication client is closed.');
    if (kIsWeb) {
      throw const NativeAuthException('Google mobile sign-in is available in the Android app. Use blueski.top on the web.');
    }
    final verifier = _randomToken(32);
    final state = _randomToken(32);
    final challenge = base64UrlEncode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    await _storage.write(key: _stateKey, value: state);
    await _storage.write(key: _verifierKey, value: verifier);

    final links = AppLinks();
    final callbackFuture = links.uriLinkStream
        .firstWhere(_isCallback)
        .timeout(const Duration(minutes: 5));
    final start = baseUri.resolve('/auth/google/mobile/start').replace(
      queryParameters: {
        'state': state,
        'code_challenge': challenge,
        'redirect_uri': _redirectUri,
      },
    );
    final opened = await launchUrl(start, mode: LaunchMode.externalApplication);
    if (!opened) {
      await _clearPendingOAuth();
      throw const NativeAuthException(
        'Testagram could not open the secure Google sign-in page. Check your browser and try again.',
        code: 'OAUTH_BROWSER_UNAVAILABLE',
      );
    }
    try {
      final callback = await callbackFuture;
      return await completeMobileOAuth(callback);
    } on TimeoutException {
      await _clearPendingOAuth();
      throw const NativeAuthException(
        'Google sign-in was not completed. Return to Testagram and try again.',
        code: 'OAUTH_CALLBACK_TIMEOUT',
      );
    }
  }

  Future<Map<String, dynamic>> completeMobileOAuth(Uri callback) async {
    if (!_isCallback(callback)) {
      throw const NativeAuthException('This is not a valid Testagram sign-in callback.');
    }
    final code = callback.queryParameters['code'] ?? '';
    final returnedState = callback.queryParameters['state'] ?? '';
    final savedState = await _storage.read(key: _stateKey);
    final verifier = await _storage.read(key: _verifierKey);
    if (code.length < 40 || savedState == null || verifier == null ||
        returnedState.isEmpty || returnedState != savedState) {
      await _clearPendingOAuth();
      throw const NativeAuthException(
        'Google sign-in could not be verified. Start again from Testagram.',
        code: 'OAUTH_STATE_INVALID',
      );
    }
    try {
      final response = await _mobilePost('/api/mobile/auth/exchange', {
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': _redirectUri,
      });
      final data = _tokenData(response);
      await _persistSession(data);
      return data;
    } finally {
      await _clearPendingOAuth();
    }
  }

  Future<void> _clearPendingOAuth() async {
    await _storage.delete(key: _stateKey);
    await _storage.delete(key: _verifierKey);
  }

  Future<Map<String, dynamic>> _mobilePost(
    String path,
    Map<String, dynamic> body, {
    String? bearer,
  }) async {
    if (_closed) throw StateError('Authentication client is closed.');
    late final http.Response response;
    try {
      response = await _http.post(
        baseUri.resolve(path),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'X-Testagram-Client': 'mobile',
          if (bearer != null) 'Authorization': 'Bearer $bearer',
        },
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const NativeAuthException('Testagram took too long to respond. Retry when your connection is stable.');
    } on http.ClientException {
      throw const NativeAuthException('Testagram could not be reached. Check your internet connection.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Testagram could not complete secure sign-in.';
      String? code;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        } else if (decoded is Map && decoded['error'] is Map) {
          message = (decoded['error']['message'] ?? message).toString();
          code = decoded['error']['code']?.toString();
        }
      } catch (_) {}
      throw NativeAuthException(message, statusCode: response.statusCode, code: code);
    }
    if (response.statusCode == 204 || response.body.isEmpty) {
      return <String, dynamic>{'ok': true, 'data': <String, dynamic>{}};
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['ok'] != true) {
        throw const FormatException();
      }
      return decoded;
    } catch (_) {
      throw const NativeAuthException('Testagram returned an invalid mobile-session response.');
    }
  }

  Map<String, dynamic> _tokenData(Map<String, dynamic> response) {
    final raw = response['data'];
    if (raw is! Map) throw const NativeAuthException('Testagram did not return a mobile session.');
    final data = Map<String, dynamic>.from(raw);
    final access = data['access_token'];
    final refresh = data['refresh_token'];
    final expires = data['expires_in'];
    if (access is! String || access.length < 40 ||
        refresh is! String || refresh.length < 40 ||
        expires is! int || expires < 60 || expires > 1800) {
      throw const NativeAuthException('Testagram returned an incomplete mobile session.');
    }
    return data;
  }

  Future<void> _persistSession(Map<String, dynamic> data) async {
    try {
      await _storage.write(key: _refreshKey, value: data['refresh_token'] as String);
    } catch (_) {
      _accessToken = null;
      _accessExpiresAt = null;
      try { await _storage.delete(key: _refreshKey); } catch (_) {}
      throw const NativeAuthException(
        'Secure Android storage is unavailable. Testagram did not save this session.',
        code: 'SECURE_STORAGE_UNAVAILABLE',
      );
    }
    _accessToken = data['access_token'] as String;
    _accessExpiresAt = DateTime.now().toUtc().add(
      Duration(seconds: data['expires_in'] as int),
    );
  }

  @override
  Future<String?> accessToken({bool forceRefresh = false}) async {
    if (_closed) return null;
    if (forceRefresh) {
      _accessToken = null;
      _accessExpiresAt = null;
    }
    final expiry = _accessExpiresAt;
    if (!forceRefresh && _accessToken != null && expiry != null &&
        expiry.isAfter(DateTime.now().toUtc().add(const Duration(seconds: 60)))) {
      return _accessToken;
    }
    return _refreshInFlight ??= _refresh().whenComplete(() => _refreshInFlight = null);
  }

  Future<String?> _refresh() async {
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh == null || refresh.isEmpty) return null;
    try {
      final response = await _mobilePost('/api/mobile/auth/refresh', {
        'refresh_token': refresh,
      });
      final data = _tokenData(response);
      await _persistSession(data);
      return _accessToken;
    } on NativeAuthException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        await clearSession();
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> signOut() async {
    final token = await accessToken();
    if (token != null) {
      await _mobilePost('/api/mobile/auth/logout', const {}, bearer: token);
    }
    await clearSession();
  }

  Future<void> clearSession() async {
    await _storage.delete(key: _refreshKey);
    _accessToken = null;
    _accessExpiresAt = null;
  }

  Future<bool> loadEmailPasswordCapability() async {
    if (_closed) return false;
    try {
      final response = await _http.get(
        baseUri.resolve('/api/auth/capabilities'),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return false;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['ok'] != true || decoded['data'] is! Map) return false;
      return decoded['data']['emailPasswordEnabled'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> signUp({
    required String email,
    required String username,
    String displayName = '',
    String termsVersion = '2026-11-28',
    String privacyVersion = '2026-11-28',
    required String password,
    required bool termsAccepted,
    required bool privacyAccepted,
    required bool ageConfirmed,
  }) async {
    await _mobilePost('/api/auth/signup', {
      'email': email.trim().toLowerCase(),
      'username': username.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase(),
      'display_name': displayName.trim(),
      'terms_version': termsVersion,
      'privacy_version': privacyVersion,
      'password': password,
      'terms_accepted': termsAccepted,
      'privacy_accepted': privacyAccepted,
      'age_confirmed': ageConfirmed,
    });
  }

  @override
  Future<void> resendVerification(String email) async {
    await _mobilePost('/api/auth/resend-verification', {'email': email.trim().toLowerCase()});
  }

  @override
  Future<void> verifyEmail(String token, {String? email}) async {
    await _mobilePost('/api/auth/verify-email', {
      'token': token.trim(),
      if (email != null && email.trim().isNotEmpty) 'email': email.trim().toLowerCase(),
    });
  }

  @override
  Future<Map<String, dynamic>> signIn({
    required String email,
    required String password,
  }) async {
    final response = await _mobilePost('/api/auth/login', {
      'email': email.trim().toLowerCase(),
      'password': password,
    });
    final data = _tokenData(response);
    await _persistSession(data);
    return data;
  }

  @override
  Future<void> requestPasswordReset(String email) async {
    await _mobilePost('/api/auth/forgot-password', {'email': email.trim().toLowerCase()});
  }

  @override
  Future<void> resetPassword({required String token, required String password}) async {
    await _mobilePost('/api/auth/reset-password', {'token': token.trim(), 'password': password});
  }

  void close() {
    _closed = true;
    _accessToken = null;
    _accessExpiresAt = null;
    _http.close();
  }
}
