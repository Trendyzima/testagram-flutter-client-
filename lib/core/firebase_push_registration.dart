import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_config.dart';
import 'backend_api.dart';

/// Registers the native FCM token only after the user has an authenticated
/// Backend API session. The Backend stores the token encrypted and returns
/// only an opaque device ID; provider credentials never enter the client.
class FirebasePushRegistration extends WidgetsBindingObserver {
  FirebasePushRegistration._({
    required this._api,
    required this._platform,
    required this._messaging,
    required this._onNotificationTap,
    required this._onForegroundMessage,
  });

  final BackendApi _api;
  final String _platform;
  final FirebaseMessaging _messaging;
  final VoidCallback _onNotificationTap;
  final VoidCallback _onForegroundMessage;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  Future<void> _registrationQueue = Future<void>.value();
  String? _deviceId;
  bool _disposed = false;
  bool _revoking = false;

  static FirebaseOptions? _optionsForCurrentPlatform() {
    final projectId = AppConfig.firebaseProjectId.trim();
    final senderId = AppConfig.firebaseMessagingSenderId.trim();
    if (projectId.isEmpty || senderId.isEmpty) return null;

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        if (AppConfig.firebaseAndroidApiKey.isEmpty ||
            AppConfig.firebaseAndroidAppId.isEmpty) {
          return null;
        }
        return FirebaseOptions(
          apiKey: AppConfig.firebaseAndroidApiKey,
          appId: AppConfig.firebaseAndroidAppId,
          messagingSenderId: senderId,
          projectId: projectId,
        );
      case TargetPlatform.iOS:
        if (AppConfig.firebaseIosApiKey.isEmpty ||
            AppConfig.firebaseIosAppId.isEmpty ||
            AppConfig.firebaseIosBundleId.isEmpty) {
          return null;
        }
        return FirebaseOptions(
          apiKey: AppConfig.firebaseIosApiKey,
          appId: AppConfig.firebaseIosAppId,
          messagingSenderId: senderId,
          projectId: projectId,
          iosBundleId: AppConfig.firebaseIosBundleId,
        );
      default:
        return null;
    }
  }

  static Future<FirebasePushRegistration?> start({
    required BackendApi api,
    required VoidCallback onNotificationTap,
    required VoidCallback onForegroundMessage,
  }) async {
    if (kIsWeb) return null;
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => '',
    };
    if (platform.isEmpty) return null;

    final options = _optionsForCurrentPlatform();
    if (options == null) return null;

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: options);
      } else {
        Firebase.app();
      }
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return null;
      }

      await messaging.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: false,
        sound: false,
      );
      final registration = FirebasePushRegistration._(
        api: api,
        platform: platform,
        messaging: messaging,
        onNotificationTap: onNotificationTap,
        onForegroundMessage: onForegroundMessage,
      );
      WidgetsBinding.instance.addObserver(registration);
      // Firebase Messaging 17 still exposes the FCM registration token API,
      // which the Backend must use with FCM HTTP v1. onRegistered emits a
      // Firebase Installation ID, not an FCM send token.
      // ignore: deprecated_member_use
      registration._tokenSubscription = messaging.onTokenRefresh.listen(
        registration._enqueueRegistration,
        onError: (_) {},
      );
      registration._openedSubscription =
          FirebaseMessaging.onMessageOpenedApp.listen(registration._handleOpenedMessage);
      registration._foregroundSubscription = FirebaseMessaging.onMessage.listen((_) {
        if (!registration._disposed) registration._onForegroundMessage();
      });

      try {
        final initialMessage = await messaging.getInitialMessage();
        if (initialMessage != null) {
          registration._handleOpenedMessage(initialMessage);
        }
        // ignore: deprecated_member_use
        final token = await messaging.getToken();
        if (token != null && token.isNotEmpty) {
          registration._enqueueRegistration(token);
          await registration._registrationQueue;
        }
      } catch (_) {
        // A later token refresh or next authenticated app start retries
        // registration. A provider outage must not block account access.
      }
      return registration;
    } catch (_) {
      // Firebase is optional until the matching native app configuration and
      // provider credentials have been provisioned.
      return null;
    }
  }

  void _handleOpenedMessage(RemoteMessage message) {
    if (_disposed || message.data['route'] != '/notifications') return;
    if ((message.data['event_id'] ?? '').toString().isEmpty) return;
    _onNotificationTap();
  }

  String? _lastRegisteredToken;

  void _enqueueRegistration(String token) {
    if (_disposed || _revoking || token.isEmpty || token == _lastRegisteredToken) return;
    _registrationQueue = _registrationQueue.then((_) async {
      if (_disposed || _revoking || token == _lastRegisteredToken) return;
      final response = await _api.registerPushDevice(
        platform: _platform,
        provider: 'fcm',
        token: token,
      );
      if (_disposed) return;
      final raw = response['data'];
      final data = raw is Map ? Map<String, dynamic>.from(raw) : response;
      final id = data['id'];
      if (id is String && id.isNotEmpty) {
        _deviceId = id;
        _lastRegisteredToken = token;
      }
    }).catchError((_) {
      // Leave the token eligible for retry on the next app resume or token
      // refresh. Never log the raw FCM token or include it in an exception.
    });
  }

  Future<void> _refreshTokenAndRegister() async {
    if (_disposed || _revoking) return;
    try {
      // ignore: deprecated_member_use
      final token = await _messaging.getToken();
      if (!_disposed && !_revoking && token != null && token.isNotEmpty) {
        _enqueueRegistration(token);
      }
    } catch (_) {
      // A temporary FCM outage is retried on the next foreground transition.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshTokenAndRegister());
    }
  }

  /// Revokes this app installation before account sign-out when possible.
  /// The server remains authoritative; a failed revoke leaves the device ID
  /// available so the caller can retry while its session is still valid.
  Future<void> revokeCurrentDevice() async {
    // Stop lifecycle and token-refresh callbacks before draining the queue.
    // Otherwise an app-resume callback could re-register the token after the
    // old device ID has been revoked but before sign-out completes.
    _revoking = true;
    await _tokenSubscription?.cancel();
    _tokenSubscription = null;
    await _registrationQueue;
    final id = _deviceId;
    if (id == null) return;
    await _api.revokePushDevice(id);
    _deviceId = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    await _tokenSubscription?.cancel();
    await _openedSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    _tokenSubscription = null;
    _openedSubscription = null;
    _foregroundSubscription = null;
  }
}
